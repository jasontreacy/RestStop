import AppKit
import CoreAudio
import CoreMediaIO
import EventKit
import IOKit.pwr_mgt

/// Read-only checks of what the Mac is doing. None of these need a permission prompt.
enum Sensors {
    static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == 0, size > 0 else { return false }
        var cams = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &cams) == 0 else { return false }
        for cam in cams {
            var run = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var on: UInt32 = 0
            var u: UInt32 = 0
            if CMIOObjectGetPropertyData(cam, &run, 0, nil, UInt32(MemoryLayout<UInt32>.size), &u, &on) == 0, on != 0 { return true }
        }
        return false
    }

    /// Bundle IDs of the apps currently recording from a microphone.
    static func micApps() -> [String] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [String] = []
        for id in ids {
            var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            var on: UInt32 = 0
            var s = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &on) == noErr, on != 0 else { continue }
            a.mSelector = kAudioProcessPropertyBundleID
            var cf: CFString? = nil
            s = UInt32(MemoryLayout<CFString?>.size)
            let err = withUnsafeMutablePointer(to: &cf) { AudioObjectGetPropertyData(id, &a, 0, nil, &s, $0) }
            if err == noErr, let b = cf as String?, !b.isEmpty, !out.contains(b) { out.append(b) }
        }
        return out
    }

    static func idleSeconds() -> Double {
        if ProcessInfo.processInfo.environment["RESTSTOP_IGNORE_IDLE"] != nil { return 0 }   // testing only
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// True while the user is mid-keystroke or mid-drag, so a break would interrupt them.
    static func busyInput() -> Bool {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 2
            || CGEventSource.buttonState(.combinedSessionState, button: .left)
    }

    /// Name of an app that is keeping the display awake (video playback, a presentation).
    static func displayAwakeHolder() -> String? {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess,
              let dict = out?.takeRetainedValue() as NSDictionary? as? [NSNumber: [[String: Any]]] else { return nil }
        for (pid, list) in dict where pid.int32Value != getpid() {
            for a in list {
                let type = a["AssertType"] as? String
                if type == "PreventUserIdleDisplaySleep" || type == "NoDisplaySleepAssertion" {
                    return (a["Process Name"] as? String) ?? "an app"
                }
            }
        }
        return nil
    }

    static func appName(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    static func isIgnored(_ bundleID: String, _ ignored: [String]) -> Bool {
        let b = bundleID.lowercased()
        return ignored.contains { !$0.isEmpty && b.contains($0.lowercased()) }
    }
}

/// Decides whether breaks should hold off right now, and why.
enum SmartPause {
    private static var cached: String?
    private static var cachedAt = Date.distantPast

    static func reason(_ s: Settings) -> String? {
        if Date().timeIntervalSince(cachedAt) < 2 { return cached }
        cachedAt = Date()
        cached = compute(s)
        return cached
    }

    private static func compute(_ s: Settings) -> String? {
        if s.pauseOnCamera, Sensors.cameraInUse() { return "Camera is on" }
        if s.pauseOnMic, let app = Sensors.micApps().first(where: { !Sensors.isIgnored($0, s.micIgnored) }) {
            return "\(Sensors.appName(app)) is using the microphone"
        }
        if s.pauseOnCalendar, let e = CalendarService.shared.currentEvent(attendeesOnly: s.calendarAttendeesOnly) {
            return "In “\(e.title ?? "an event")”"
        }
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, s.pauseApps.contains(front) {
            return "\(Sensors.appName(front)) is in front"
        }
        if s.pauseOnVideo, let who = Sensors.displayAwakeHolder() { return "\(who) is keeping the screen awake" }
        return nil
    }
}

/// One shared connection to the Mac's Calendar and Reminders, refreshed about once a minute.
final class CalendarService: ObservableObject {
    static let shared = CalendarService()
    let store = EKEventStore()
    @Published var eventsAuthorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    @Published var remindersAuthorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    @Published private(set) var events: [EKEvent] = []
    private(set) var reminders: [EKReminder] = []
    private var lastFetch = Date.distantPast

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.lastFetch = .distantPast
        }
    }

    func requestEvents() {
        store.requestFullAccessToEvents { ok, _ in
            DispatchQueue.main.async { self.eventsAuthorized = ok; self.lastFetch = .distantPast }
        }
    }

    func requestReminders() {
        store.requestFullAccessToReminders { ok, _ in
            DispatchQueue.main.async { self.remindersAuthorized = ok; self.lastFetch = .distantPast }
        }
    }

    /// Notices access that was granted or taken away in System Settings while RestStop was running.
    private func recheckAccess() {
        let ev = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        let rem = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        if (ev && !eventsAuthorized) || (rem && !remindersAuthorized) { store.reset() }
        if ev != eventsAuthorized { eventsAuthorized = ev }
        if rem != remindersAuthorized { remindersAuthorized = rem }
    }

    /// Asks for calendar access, or opens System Settings if macOS won't ask again.
    func requestOrOpenSettings() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: requestEvents()
        case .fullAccess: recheckAccess()
        default:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func refreshIfNeeded(wantReminders: Bool, force: Bool = false) {
        guard force || Date().timeIntervalSince(lastFetch) > 60 else { return }
        lastFetch = Date()
        recheckAccess()
        let now = Date()
        if eventsAuthorized {
            let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-12 * 3600), end: now.addingTimeInterval(24 * 3600), calendars: nil)
            events = store.events(matching: pred).filter { e in
                !e.isAllDay && e.status != .canceled
                    && e.attendees?.first(where: { $0.isCurrentUser })?.participantStatus != .declined
            }.sorted { $0.startDate < $1.startDate }
        } else { events = [] }
        if wantReminders && remindersAuthorized {
            let pred = store.predicateForIncompleteReminders(withDueDateStarting: now.addingTimeInterval(-3600), ending: now.addingTimeInterval(24 * 3600), calendars: nil)
            store.fetchReminders(matching: pred) { found in
                DispatchQueue.main.async { self.reminders = found ?? [] }
            }
        } else { reminders = [] }
    }

    func currentEvent(attendeesOnly: Bool) -> EKEvent? {
        let now = Date()
        return events.first { $0.startDate <= now && $0.endDate > now && (!attendeesOnly || $0.hasAttendees) }
    }
}
