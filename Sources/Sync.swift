import CryptoKit
import Foundation
import Network

/// Another Mac this one is paired with. `key` is the private key the two share.
struct Peer: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var key: String
}

/// Pairs this Mac with up to three others on the same network and keeps settings and
/// break actions in step. Macs find each other with Bonjour (the same thing AirPrint uses);
/// everything sent is encrypted with a key created during pairing. Nothing leaves the local network.
final class SyncService: ObservableObject {
    static let maxPeers = 3
    static let serviceType = "_reststop._tcp"

    @Published private(set) var peers: [Peer] = []
    @Published private(set) var online: Set<String> = []
    @Published private(set) var nearby = 0
    @Published private(set) var pairingCode: String?
    @Published var status = ""
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "syncEnabled")
            if enabled { startNetwork() } else { stopNetwork() }
        }
    }

    let deviceID: String
    let deviceName: String
    var settingsProvider: (() -> (Data, Double))?
    var onSettings: ((Data, Double) -> Void)?
    var onEvent: ((String, Double) -> Void)?

    private let defaults: UserDefaults
    private let peersFile: URL
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var endpoints: [String: NWEndpoint] = [:]
    private var live: [ObjectIdentifier: NWConnection] = [:]
    private var codeExpires = Date.distantPast
    private var failedAttempts = 0

    private var testPort: NWEndpoint.Port?
    private var manual: [String: NWEndpoint] = [:]

    /// Self-test only: reach another copy on this Mac directly, without Bonjour.
    func injectLocalPeer(id: String, port: UInt16) {
        manual[id] = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        endpoints.merge(manual) { _, new in new }
        nearby = endpoints.count
    }

    init(profile: String? = nil, testPort: UInt16? = nil) {
        self.testPort = testPort.flatMap { NWEndpoint.Port(rawValue: $0) }
        defaults = profile.flatMap { UserDefaults(suiteName: "local.reststop.\($0)") } ?? .standard
        if let id = defaults.string(forKey: "deviceID") { deviceID = id } else {
            deviceID = UUID().uuidString
            defaults.set(deviceID, forKey: "deviceID")
        }
        deviceName = (Host.current().localizedName ?? "Mac") + (profile.map { " (\($0))" } ?? "")
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RestStop" + (profile.map { "-\($0)" } ?? ""))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        peersFile = dir.appendingPathComponent("peers.json")
        enabled = defaults.bool(forKey: "syncEnabled")
        if let d = try? Data(contentsOf: peersFile), let p = try? JSONDecoder().decode([Peer].self, from: d) { peers = p }
    }

    func start() { if enabled { startNetwork() } }

    // MARK: Network

    private func startNetwork() {
        guard listener == nil else { return }
        do {
            let l = try testPort.map { try NWListener(using: .tcp, on: $0) } ?? NWListener(using: .tcp)
            l.service = NWListener.Service(name: deviceID, type: Self.serviceType)
            l.serviceRegistrationUpdateHandler = { change in dbg("registration \(change)") }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] st in
                dbg("listener \(st)")
                if case .failed(let e) = st { self?.status = "Couldn't start sharing: \(e.localizedDescription)" }
            }
            l.start(queue: .main)
            listener = l
        } catch {
            status = "Couldn't start sharing: \(error.localizedDescription)"
        }
        let b = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in self?.found(results) }
        b.stateUpdateHandler = { [weak self] st in
            dbg("browser \(st)")
            switch st {
            case .failed(let e), .waiting(let e):
                self?.status = "Can't look for other Macs (\(e.localizedDescription)). Check System Settings › Privacy & Security › Local Network."
            default: break
            }
        }
        b.start(queue: .main)
        browser = b
    }

    private func stopNetwork() {
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        endpoints = [:]; online = []; nearby = 0; pairingCode = nil
    }

    private func found(_ results: Set<NWBrowser.Result>) {
        dbg("found \(results.map { "\($0.endpoint)" })")
        var eps: [String: NWEndpoint] = [:]
        for r in results {
            if case let .service(name, _, _, _) = r.endpoint, name != deviceID { eps[name] = r.endpoint }
        }
        eps.merge(manual) { _, new in new }
        let fresh = Set(eps.keys).subtracting(endpoints.keys)
        endpoints = eps
        nearby = eps.count
        online = Set(peers.map(\.id)).intersection(eps.keys)
        for p in peers where fresh.contains(p.id) { sendSettings(to: p) }
    }

    private func track(_ c: NWConnection) {
        live[ObjectIdentifier(c)] = c
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self, weak c] in
            if let c { self?.drop(c) }
        }
    }

    private func drop(_ c: NWConnection) {
        guard live.removeValue(forKey: ObjectIdentifier(c)) != nil else { return }
        c.cancel()
    }

    // MARK: Messages on the wire: 4-byte length, then JSON

    private func sendFrame(_ c: NWConnection, _ obj: [String: Any], then: (() -> Void)? = nil) {
        guard let body = try? JSONSerialization.data(withJSONObject: obj) else { then?(); return }
        var len = UInt32(body.count).bigEndian
        c.send(content: Data(bytes: &len, count: 4) + body, completion: .contentProcessed { _ in then?() })
    }

    private func readFrame(_ c: NWConnection, _ done: @escaping ([String: Any]?) -> Void) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { head, _, _, _ in
            guard let head, head.count == 4 else { done(nil); return }
            let n = head.reduce(0) { ($0 << 8) | Int($1) }
            guard n > 0, n < 1_000_000 else { done(nil); return }
            c.receive(minimumIncompleteLength: n, maximumLength: n) { body, _, _, _ in
                guard let body, body.count == n,
                      let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { done(nil); return }
                done(obj)
            }
        }
    }

    private static func seal(_ payload: [String: Any], _ key: SymmetricKey) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let box = try? ChaChaPoly.seal(data, using: key) else { return "" }
        return box.combined.base64EncodedString()
    }

    private static func open(_ text: String, _ key: SymmetricKey) -> [String: Any]? {
        guard let data = Data(base64Encoded: text), let box = try? ChaChaPoly.SealedBox(combined: data),
              let plain = try? ChaChaPoly.open(box, using: key) else { return nil }
        return try? JSONSerialization.jsonObject(with: plain) as? [String: Any]
    }

    private static func codeKey(_ code: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(code.utf8)),
                               salt: Data("reststop-pair-v1".utf8), outputByteCount: 32)
    }

    // MARK: Incoming

    private func accept(_ c: NWConnection) {
        dbg("incoming connection")
        track(c)
        c.start(queue: .main)
        readFrame(c) { [weak self] msg in
            guard let self else { return }
            guard let msg, let from = msg["from"] as? String, let kind = msg["kind"] as? String,
                  let box = msg["box"] as? String else { self.drop(c); return }
            if kind == "pair" {
                self.handlePair(c, from: from, box: box)
            } else {
                if kind == "msg", let peer = self.peers.first(where: { $0.id == from }),
                   let key = Data(base64Encoded: peer.key),
                   let payload = Self.open(box, SymmetricKey(data: key)) {
                    self.handle(payload, from: peer)
                }
                self.drop(c)
            }
        }
    }

    private func handlePair(_ c: NWConnection, from: String, box: String) {
        func refuse() { sendFrame(c, ["from": deviceID, "kind": "pairFail", "box": ""]) { [weak self] in self?.drop(c) } }
        guard let code = pairingCode, Date() < codeExpires else { refuse(); return }
        let key = Self.codeKey(code)
        guard let hello = Self.open(box, key), let name = hello["name"] as? String else {
            failedAttempts += 1
            if failedAttempts >= 5 { pairingCode = nil; status = "Too many wrong codes. Make a new code." }
            refuse(); return
        }
        guard peers.count < Self.maxPeers || peers.contains(where: { $0.id == from }) else {
            status = "Already paired with \(Self.maxPeers) devices."
            refuse(); return
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &bytes)
        let shared = Data(bytes).base64EncodedString()
        addPeer(Peer(id: from, name: name, key: shared))
        pairingCode = nil
        status = "Paired with \(name)."
        sendFrame(c, ["from": deviceID, "kind": "pairOK", "box": Self.seal(["name": deviceName, "key": shared], key)]) { [weak self] in
            self?.drop(c)
        }
    }

    private func handle(_ p: [String: Any], from peer: Peer) {
        guard let ts = p["ts"] as? Double, abs(Date().timeIntervalSince1970 - ts) < 120,
              let type = p["type"] as? String else { return }
        switch type {
        case "settings":
            if let json = (p["json"] as? String).flatMap({ Data(base64Encoded: $0) }), let at = p["modifiedAt"] as? Double {
                onSettings?(json, at)
            }
        case "event":
            if let name = p["name"] as? String { onEvent?(name, p["value"] as? Double ?? 0) }
        case "unpair":
            removePeer(peer.id)
        default: break
        }
    }

    // MARK: Pairing

    /// Shows a 6-digit code on this Mac. Type it on the other Mac within two minutes.
    func makeCode() {
        let code = String(format: "%06d", Int.random(in: 0..<1_000_000))
        pairingCode = code
        codeExpires = Date().addingTimeInterval(120)
        failedAttempts = 0
        status = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            if self?.pairingCode == code { self?.pairingCode = nil }
        }
    }

    /// Used only by the built-in pairing self-test.
    func forceCode(_ code: String) {
        pairingCode = code
        codeExpires = Date().addingTimeInterval(120)
        failedAttempts = 0
    }

    /// Joins the Mac that is showing `code`.
    func pair(code raw: String) {
        let code = raw.filter(\.isNumber)
        guard code.count == 6 else { status = "The code is 6 digits."; return }
        guard peers.count < Self.maxPeers else { status = "Already paired with \(Self.maxPeers) devices. Unpair one first."; return }
        let targets = endpoints.filter { id, _ in !peers.contains { $0.id == id } }
        guard !targets.isEmpty else {
            status = "No other Mac running RestStop with pairing turned on was found on this network."
            return
        }
        status = "Pairing…"
        let key = Self.codeKey(code)
        var pending = targets.count
        var succeeded = false
        for (id, endpoint) in targets {
            let c = NWConnection(to: endpoint, using: .tcp)
            track(c)
            var finished = false
            let finish: (Bool) -> Void = { [weak self] ok in
                guard let self, !finished else { return }
                finished = true
                pending -= 1
                if ok { succeeded = true }
                self.drop(c)
                if pending == 0 && !succeeded { self.status = "No Mac accepted that code. Check it and try again." }
            }
            c.stateUpdateHandler = { [weak self] st in
                dbg("pair connection \(st)")
                guard let self else { return }
                switch st {
                case .ready:
                    self.sendFrame(c, ["from": self.deviceID, "kind": "pair", "box": Self.seal(["name": self.deviceName], key)])
                    self.readFrame(c) { reply in
                        guard let reply, reply["kind"] as? String == "pairOK", reply["from"] as? String == id,
                              let p = (reply["box"] as? String).flatMap({ Self.open($0, key) }),
                              let name = p["name"] as? String, let shared = p["key"] as? String else { finish(false); return }
                        let peer = Peer(id: id, name: name, key: shared)
                        self.addPeer(peer)
                        self.status = "Paired with \(name)."
                        finish(true)
                        self.sendSettings(to: peer)
                    }
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            c.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { finish(false) }
        }
    }

    private func addPeer(_ p: Peer) {
        peers.removeAll { $0.id == p.id }
        peers.append(p)
        savePeers()
    }

    private func removePeer(_ id: String) {
        peers.removeAll { $0.id == id }
        savePeers()
    }

    private func savePeers() {
        online = Set(peers.map(\.id)).intersection(endpoints.keys)
        guard let d = try? JSONEncoder().encode(peers) else { return }
        try? d.write(to: peersFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: peersFile.path)
    }

    func unpair(_ peer: Peer) {
        send(["type": "unpair"], to: peer)
        removePeer(peer.id)
    }

    // MARK: Outgoing

    private func send(_ payload: [String: Any], to peer: Peer) {
        guard enabled, let endpoint = endpoints[peer.id], let key = Data(base64Encoded: peer.key) else { return }
        var p = payload
        p["ts"] = Date().timeIntervalSince1970
        let c = NWConnection(to: endpoint, using: .tcp)
        track(c)
        c.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                self.sendFrame(c, ["from": self.deviceID, "kind": "msg", "box": Self.seal(p, SymmetricKey(data: key))]) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.drop(c) }
                }
            case .failed: self.drop(c)
            default: break
            }
        }
        c.start(queue: .main)
    }

    private func sendSettings(to peer: Peer) {
        guard let (json, at) = settingsProvider?() else { return }
        send(["type": "settings", "json": json.base64EncodedString(), "modifiedAt": at], to: peer)
    }

    func pushSettings() { peers.forEach(sendSettings) }

    func sendEvent(_ name: String, _ value: Double) {
        peers.forEach { send(["type": "event", "name": name, "value": value], to: $0) }
    }
}

/// Prints network details when RESTSTOP_DEBUG is set (for troubleshooting pairing).
func dbg(_ text: @autoclosure () -> String) {
    if ProcessInfo.processInfo.environment["RESTSTOP_DEBUG"] != nil { print("  debug: \(text())") }
}
