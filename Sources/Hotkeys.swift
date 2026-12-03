import AppKit
import Carbon.HIToolbox

/// The things a keyboard shortcut can do, in the order Settings lists them.
struct HotkeyAction: Identifiable {
    let id: String
    let title: String

    static let all = [
        HotkeyAction(id: "breakNow", title: "Take a break now"),
        HotkeyAction(id: "longBreakNow", title: "Take a long break now"),
        HotkeyAction(id: "togglePause", title: "Pause or resume breaks"),
        HotkeyAction(id: "skip", title: "Skip the current or next break"),
        HotkeyAction(id: "snooze", title: "Snooze the break"),
        HotkeyAction(id: "settings", title: "Open Settings"),
    ]
}

/// System-wide keyboard shortcuts. Uses the standard macOS hot-key service, so no permission is needed.
final class HotkeyCenter {
    static let shared = HotkeyCenter()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var wanted: [(Hotkey, () -> Void)] = []
    private var installed = false
    private var suspended = false

    private func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = id.id
            DispatchQueue.main.async { HotkeyCenter.shared.handlers[n]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func set(_ list: [(Hotkey, () -> Void)]) {
        wanted = list
        apply()
    }

    private func apply() {
        install()
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        handlers = [:]
        guard !suspended else { return }
        for (i, (key, action)) in wanted.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x5253_5450), id: UInt32(i + 1))
            if RegisterEventHotKey(key.keyCode, key.mods, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
                handlers[UInt32(i + 1)] = action
            }
        }
    }

    /// Turns shortcuts off while the user is recording a new one.
    func suspend() { suspended = true; apply() }
    func resume() { suspended = false; apply() }

    static func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static func label(_ e: NSEvent) -> String {
        let f = e.modifierFlags
        var out = ""
        if f.contains(.control) { out += "⌃" }
        if f.contains(.option) { out += "⌥" }
        if f.contains(.shift) { out += "⇧" }
        if f.contains(.command) { out += "⌘" }
        let special: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                         122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
                                         100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        return out + (special[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "?").uppercased())
    }
}
