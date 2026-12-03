import Foundation

/// A meeting service RestStop recognizes in calendar links (Zoom, Meet, Teams…). Users can edit the list.
struct MeetingProvider: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// Web addresses that belong to this service. A link matches if its host is one of these or ends with ".<domain>".
    var domains: [String]

    init(id: String = UUID().uuidString, name: String, domains: [String]) {
        self.id = id
        self.name = name
        self.domains = domains
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Meeting app"
        domains = try c.decodeIfPresent([String].self, forKey: .domains) ?? []
    }

    static let defaults: [MeetingProvider] = [
        MeetingProvider(id: "zoom", name: "Zoom", domains: ["zoom.us", "zoomgov.com"]),
        MeetingProvider(id: "meet", name: "Google Meet", domains: ["meet.google.com"]),
        MeetingProvider(id: "teams", name: "Microsoft Teams", domains: ["teams.microsoft.com", "teams.live.com"]),
        MeetingProvider(id: "webex", name: "Webex", domains: ["webex.com"]),
        MeetingProvider(id: "whereby", name: "Whereby", domains: ["whereby.com"]),
        MeetingProvider(id: "goto", name: "GoTo Meeting", domains: ["gotomeeting.com", "gotomeet.me"]),
        MeetingProvider(id: "chime", name: "Amazon Chime", domains: ["chime.aws"]),
        MeetingProvider(id: "around", name: "Around", domains: ["around.co"]),
        MeetingProvider(id: "jitsi", name: "Jitsi", domains: ["meet.jit.si"]),
        MeetingProvider(id: "bluejeans", name: "BlueJeans", domains: ["bluejeans.com"]),
    ]

    func matches(host: String) -> Bool {
        let h = host.lowercased()
        return domains.contains { d in
            let d = d.trimmingCharacters(in: .whitespaces).lowercased()
            return !d.isEmpty && (h == d || h.hasSuffix("." + d))
        }
    }
}

/// One user rule: "meetings on this calendar / with this client / in this app → open them like this".
/// Rules are checked top to bottom and the first one that fits wins.
struct JoinRule: Codable, Equatable, Identifiable {
    enum OpenWith: String, Codable, CaseIterable {
        case systemDefault, app, browser
    }

    var id = UUID().uuidString
    var name = "New rule"
    var enabled = true
    /// Calendar identifiers. Empty means any calendar.
    var calendarIDs: [String] = []
    /// Comma-separated words, names or email domains (e.g. "acme.com, Acme"). Empty means anyone.
    var clientTerms = ""
    /// A MeetingProvider id. Empty means any meeting app.
    var providerID = ""
    var openWith: OpenWith = .systemDefault
    /// The app to open the link in when openWith == .app (e.g. the Zoom or Teams app).
    var appBundleID = ""
    /// The browser to open the link in when openWith == .browser.
    var browserBundleID = ""
    /// A Chrome-style profile folder name (e.g. "Profile 1"). Empty means the browser's last-used profile.
    var browserProfile = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = JoinRule()
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? d.id
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        calendarIDs = try c.decodeIfPresent([String].self, forKey: .calendarIDs) ?? d.calendarIDs
        clientTerms = try c.decodeIfPresent(String.self, forKey: .clientTerms) ?? d.clientTerms
        providerID = try c.decodeIfPresent(String.self, forKey: .providerID) ?? d.providerID
        openWith = (try? c.decodeIfPresent(OpenWith.self, forKey: .openWith)) ?? d.openWith
        appBundleID = try c.decodeIfPresent(String.self, forKey: .appBundleID) ?? d.appBundleID
        browserBundleID = try c.decodeIfPresent(String.self, forKey: .browserBundleID) ?? d.browserBundleID
        browserProfile = try c.decodeIfPresent(String.self, forKey: .browserProfile) ?? d.browserProfile
    }

    var terms: [String] {
        clientTerms.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }
}

/// What RestStop knows about an event when deciding how to join it.
struct MeetingContext: Equatable {
    var calendarID = ""
    var calendarTitle = ""
    var title = ""
    var location: String?
    var notes: String?
    var url: String?
    var organizer: String?
    var attendees: [String] = []   // names and email addresses

    var linkSources: [String?] { [url, location, notes] }
}

/// How the Join button will open a meeting.
struct JoinPlan: Equatable {
    var link: URL
    var provider: MeetingProvider
    var rule: JoinRule?   // nil = no rule fit, so the Mac's default app opens it
}

enum JoinRules {
    private static let linkPattern = try? NSRegularExpression(pattern: #"https?://[^\s<>"']+"#, options: .caseInsensitive)

    /// Every meeting link in the texts, in order, with the service it belongs to.
    static func links(in texts: [String?], providers: [MeetingProvider]) -> [(url: URL, provider: MeetingProvider)] {
        guard let re = linkPattern, !providers.isEmpty else { return [] }
        var out: [(url: URL, provider: MeetingProvider)] = []
        for t in texts.compactMap({ $0 }) {
            for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
                guard let r = Range(m.range, in: t) else { continue }
                var raw = String(t[r])
                while let last = raw.last, ").,;]>".contains(last) { raw.removeLast() }
                guard let url = unwrap(URL(string: raw)), let host = url.host,
                      let p = providers.first(where: { $0.matches(host: host) }),
                      !out.contains(where: { $0.url == url }) else { continue }
                out.append((url: url, provider: p))
            }
        }
        return out
    }

    /// Outlook often wraps links in a "safe links" redirect. Use the real address inside it.
    static func unwrap(_ url: URL?) -> URL? {
        guard let url, let host = url.host?.lowercased(), host.hasSuffix("safelinks.protection.outlook.com"),
              let inner = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value
        else { return url }
        return URL(string: inner) ?? url
    }

    /// The Zoom and Teams apps only go straight into a meeting when the link uses their own
    /// scheme (zoommtg:, msteams:), which is what the web page does after you click "Open app".
    /// Returns that form of the link for those apps, or nil when the plain link should be used.
    static func appLink(_ url: URL, appBundleID: String) -> URL? {
        guard let host = url.host?.lowercased(),
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch appBundleID {
        case "us.zoom.xos":
            // https://acme.zoom.us/j/123?pwd=abc  →  zoommtg://acme.zoom.us/join?action=join&confno=123&pwd=abc
            let parts = url.path.split(separator: "/")
            guard host == "zoom.us" || host.hasSuffix(".zoom.us") || host == "zoomgov.com" || host.hasSuffix(".zoomgov.com"),
                  parts.count >= 2, parts[0] == "j", !parts[1].isEmpty, parts[1].allSatisfy(\.isNumber) else { return nil }
            let kept = (c.queryItems ?? []).filter { $0.name != "action" && $0.name != "confno" }
            c.scheme = "zoommtg"
            c.path = "/join"
            c.queryItems = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(parts[1]))] + kept
            return c.url
        case "com.microsoft.teams2", "com.microsoft.teams":
            guard host == "teams.microsoft.com" else { return nil }
            c.scheme = "msteams"
            return c.url
        default:
            return nil
        }
    }

    /// True if the rule's calendar and client conditions fit the event (the meeting app is checked separately).
    static func fits(_ rule: JoinRule, _ ctx: MeetingContext) -> Bool {
        guard rule.enabled else { return false }
        if !rule.calendarIDs.isEmpty && !rule.calendarIDs.contains(ctx.calendarID) { return false }
        let terms = rule.terms
        if !terms.isEmpty {
            let hay = ([ctx.title, ctx.calendarTitle, ctx.location ?? "", ctx.notes ?? "", ctx.url ?? "", ctx.organizer ?? ""]
                       + ctx.attendees).joined(separator: "\n").lowercased()
            if !terms.contains(where: { hay.contains($0) }) { return false }
        }
        return true
    }

    /// Picks the link to open and the first rule that fits. Nil if the event has no meeting link.
    static func plan(for ctx: MeetingContext, rules: [JoinRule], providers: [MeetingProvider]) -> JoinPlan? {
        let found = links(in: ctx.linkSources, providers: providers)
        guard let first = found.first else { return nil }
        for rule in rules where fits(rule, ctx) {
            if rule.providerID.isEmpty { return JoinPlan(link: first.url, provider: first.provider, rule: rule) }
            if let l = found.first(where: { $0.provider.id == rule.providerID }) {
                return JoinPlan(link: l.url, provider: l.provider, rule: rule)
            }
        }
        return JoinPlan(link: first.url, provider: first.provider, rule: nil)
    }
}

/// Chooses which meeting the menu shows.
enum MeetingPicker {
    /// One that starts in the next 15 minutes if there is one (you're about to join it); otherwise the
    /// one going on now (the latest to start, so an all-day "focus" block doesn't hide a real meeting);
    /// otherwise the next to start within 12 hours.
    static func forMenu<T>(_ items: [T], now: Date, start: (T) -> Date, end: (T) -> Date) -> T? {
        let live = items.filter { end($0) > now }
        let next = live.filter { start($0) > now }.min { start($0) < start($1) }
        if let next, start(next).timeIntervalSince(now) <= 15 * 60 { return next }
        if let current = live.filter({ start($0) <= now }).max(by: { start($0) < start($1) }) { return current }
        if let next, start(next).timeIntervalSince(now) <= 12 * 3600 { return next }
        return nil
    }
}
