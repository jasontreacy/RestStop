import Foundation

/// A global keyboard shortcut: the key, its modifier keys, and how to show it.
struct Hotkey: Codable, Equatable {
    var keyCode: UInt32
    var mods: UInt32   // Carbon modifier bits
    var label: String
}

/// Every user-adjustable setting. All of it syncs between paired Macs.
struct Settings: Codable, Equatable {
    // Breaks
    var workMinutes: Double = 20
    var breakSeconds: Double = 20
    var longBreaksEnabled = false
    var longBreakEvery = 3
    var longBreakMinutes: Double = 5
    var warningSeconds: Double = 10
    var allowSkip = true
    var skipDelaySeconds: Double = 0
    var snoozeMinutes: Double = 5
    var breakMessage = "Look at something far away"
    var longBreakMessage = "Stand up, stretch, get some water"
    var playSounds = true
    var showCountdownInMenuBar = true
    var theme = "dusk"
    var overlayGlass = true

    // Smart pause
    var pauseOnCamera = true
    var pauseOnMic = true
    var micIgnored: [String] = ["com.rogueamoeba", "screenpipe", "screenpi.pe", "superwhisper", "wispr",
                                "com.apple.corespeech", "com.apple.SpeechRecognitionCore", "com.apple.siri",
                                "com.apple.assistant", "com.apple.controlcenter"]
    var pauseOnCalendar = false
    var calendarAttendeesOnly = false
    var pauseOnVideo = false
    var pauseApps: [String] = []
    var deferWhileTyping = true
    var cooldownSeconds: Double = 60
    var idleResetMinutes: Double = 5

    // Working hours
    var hoursEnabled = false
    var hoursStart = 9 * 60
    var hoursEnd = 18 * 60
    var hoursDays = [2, 3, 4, 5, 6]   // 1 = Sunday

    // Blink and posture reminders
    var blinkEnabled = false
    var blinkMinutes: Double = 10
    var blinkText = "Blink"
    var postureEnabled = false
    var postureMinutes: Double = 30
    var postureText = "Check your posture"
    var postureVaried = true
    var postureTips: [String] = Settings.defaultPostureTips
    var reminderSound = false
    var reminderSeconds: Double = 4

    // Full-screen meeting alerts
    var alertsEnabled = false
    var alertLeadMinutes: Double = 1
    var alertAttendeesOnly = false
    var alertReminders = false
    var alertAutoCloseMinutes: Double = 6
    var alertSound = true
    var alertExcludedCalendars: [String] = []
    var showNextEventInMenu = true

    // Join button: which app opens a meeting. Rules are checked top to bottom; first fit wins.
    var joinRules: [JoinRule] = []
    var meetingProviders: [MeetingProvider] = MeetingProvider.defaults

    // Paired devices
    var syncTimers = true

    // Keyboard shortcuts (control + option + command + letter by default)
    var hotkeys: [String: Hotkey] = [
        "breakNow": Hotkey(keyCode: 11, mods: 6400, label: "⌃⌥⌘B"),
        "togglePause": Hotkey(keyCode: 35, mods: 6400, label: "⌃⌥⌘P"),
        "skip": Hotkey(keyCode: 1, mods: 6400, label: "⌃⌥⌘S"),
        "snooze": Hotkey(keyCode: 2, mods: 6400, label: "⌃⌥⌘D"),
    ]

    static let defaultPostureTips = [
        "Shoulders down and back",
        "Feet flat on the floor",
        "Sit back and let the chair hold you",
        "Chin in, ears over your shoulders",
        "Top of the screen at eye level",
        "Unclench your jaw",
        "Relax your hands and wrists",
        "Roll your shoulders a few times",
        "Elbows by your sides, bent about 90°",
        "Breathe in deep and sit tall",
        "Stand up for a moment",
        "Tilt your head gently side to side",
    ]

    /// The posture text to show for the nth reminder: cycles through the tips, or the single message.
    func postureMessage(_ n: Int) -> String {
        let tips = postureTips.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard postureVaried, !tips.isEmpty else { return postureText }
        return tips[((n % tips.count) + tips.count) % tips.count]
    }

    /// True if breaks should run at this moment under the working-hours setting.
    /// `weekday` is 1 for Sunday; `minute` is minutes since midnight.
    func withinHours(weekday: Int, minute: Int) -> Bool {
        guard hoursEnabled else { return true }
        if hoursStart <= hoursEnd {
            return hoursDays.contains(weekday) && minute >= hoursStart && minute < hoursEnd
        }
        // Overnight hours (say 22:00 to 06:00): the early-morning part belongs to the day before.
        if minute >= hoursStart { return hoursDays.contains(weekday) }
        if minute < hoursEnd { return hoursDays.contains(weekday == 1 ? 7 : weekday - 1) }
        return false
    }

    /// Decodes saved settings, filling in defaults for anything missing (e.g. after an update).
    static func decode(_ data: Data) -> Settings? {
        guard let defData = try? JSONEncoder().encode(Settings()),
              let def = try? JSONSerialization.jsonObject(with: defData) as? [String: Any],
              let got = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let merged = def.merging(got) { _, new in new }
        guard let out = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: out)
    }
}

final class SettingsStore: ObservableObject {
    @Published var s: Settings {
        didSet {
            guard s != oldValue else { return }
            save()
            if !applyingRemote {
                modifiedAt = Date().timeIntervalSince1970
                UserDefaults.standard.set(modifiedAt, forKey: "settingsModifiedAt")
                onLocalChange?()
            }
            onChange?()
        }
    }
    private(set) var modifiedAt: Double
    private var applyingRemote = false
    var onChange: (() -> Void)?
    var onLocalChange: (() -> Void)?

    init() {
        let d = UserDefaults.standard
        s = d.data(forKey: "settings").flatMap(Settings.decode) ?? Settings()
        modifiedAt = d.double(forKey: "settingsModifiedAt")
    }

    var encoded: Data { (try? JSONEncoder().encode(s)) ?? Data() }

    private func save() { UserDefaults.standard.set(encoded, forKey: "settings") }

    /// Takes settings from a paired Mac if they are newer than ours.
    func applyRemote(_ data: Data, modifiedAt remote: Double) {
        guard remote > modifiedAt, let new = Settings.decode(data) else { return }
        applyingRemote = true
        modifiedAt = remote
        UserDefaults.standard.set(remote, forKey: "settingsModifiedAt")
        s = new
        applyingRemote = false
    }
}

func clock(_ t: TimeInterval) -> String {
    let n = max(0, Int(t.rounded(.up)))
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, (n % 3600) / 60, n % 60)
                     : String(format: "%d:%02d", n / 60, n % 60)
}
