import AppKit
import EventKit
import SwiftUI

/// One thing to alert about: a calendar event or a due reminder.
struct AlertItem: Equatable {
    var key: String
    var title: String
    var start: Date
    var end: Date?
    var location: String?
    var join: JoinPlan?
    var isReminder = false

    var link: URL? { join?.link }
}

/// Shows a full-screen alert shortly before a calendar event (or when a reminder is due).
final class AlertManager: ObservableObject {
    @Published private(set) var current: AlertItem?
    private var handled: Set<String> = []
    private var snoozed: [String: Date] = [:]
    private var shownAt = Date()
    private var glass = true
    private let overlay = OverlayController(level: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1))

    private func candidates(_ s: Settings) -> [AlertItem] {
        let cal = CalendarService.shared
        var out: [AlertItem] = cal.events.compactMap { e in
            guard !s.alertExcludedCalendars.contains(e.calendar.calendarIdentifier),
                  !s.alertAttendeesOnly || e.hasAttendees else { return nil }
            return AlertItem(key: "\(e.eventIdentifier ?? e.title ?? "")@\(e.startDate.timeIntervalSince1970)",
                             title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                             location: e.location.flatMap { $0.isEmpty ? nil : $0 },
                             join: Self.plan(for: e, s))
        }
        if s.alertReminders {
            out += cal.reminders.compactMap { r in
                guard let due = r.dueDateComponents.flatMap({ Calendar.current.date(from: $0) }),
                      r.dueDateComponents?.hour != nil else { return nil }
                return AlertItem(key: "r:\(r.calendarItemIdentifier)@\(due.timeIntervalSince1970)",
                                 title: r.title ?? "Reminder", start: due, isReminder: true)
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    static func context(_ e: EKEvent) -> MeetingContext {
        func person(_ p: EKParticipant) -> String {
            [p.name, p.url.absoluteString.replacingOccurrences(of: "mailto:", with: "")].compactMap { $0 }.joined(separator: " ")
        }
        return MeetingContext(calendarID: e.calendar?.calendarIdentifier ?? "", calendarTitle: e.calendar?.title ?? "",
                              title: e.title ?? "", location: e.location, notes: e.notes, url: e.url?.absoluteString,
                              organizer: e.organizer.map(person), attendees: (e.attendees ?? []).map(person))
    }

    static func plan(for e: EKEvent, _ s: Settings) -> JoinPlan? {
        JoinRules.plan(for: context(e), rules: s.joinRules, providers: s.meetingProviders)
    }

    func tick(_ s: Settings) {
        let now = Date()
        glass = s.overlayGlass
        if current != nil {
            if s.alertAutoCloseMinutes > 0, now.timeIntervalSince(shownAt) > s.alertAutoCloseMinutes * 60 { dismiss() }
            return
        }
        guard s.alertsEnabled else { return }
        for item in candidates(s) where !handled.contains(item.key) {
            if let until = snoozed[item.key] {
                if until > now { continue }
            } else {
                let lead = item.isReminder ? 0 : s.alertLeadMinutes * 60
                guard now >= item.start.addingTimeInterval(-lead), now < item.start.addingTimeInterval(600) else { continue }
            }
            show(item, sound: s.alertSound)
            break
        }
    }

    func show(_ item: AlertItem, sound: Bool) {
        current = item
        shownAt = Date()
        snoozed[item.key] = nil
        overlay.show { AlertView(item: item, manager: self, glass: glass) }
        if sound { NSSound(named: "Submarine")?.play() }
    }

    func showTest() {
        show(AlertItem(key: "test-\(Date().timeIntervalSince1970)", title: "Example meeting",
                       start: Date().addingTimeInterval(60), end: Date().addingTimeInterval(1860),
                       location: "This is a test alert", join: nil), sound: true)
    }

    func dismiss() {
        if let c = current { handled.insert(c.key) }
        current = nil
        overlay.hide()
    }

    func snooze(until: Date) {
        if let c = current { snoozed[c.key] = until }
        current = nil
        overlay.hide()
    }

    func join() {
        if let plan = current?.join { JoinLauncher.open(plan) }
        dismiss()
    }
}

struct AlertView: View {
    let item: AlertItem
    let manager: AlertManager
    let glass: Bool

    private func countdown(_ now: Date) -> String {
        let d = item.start.timeIntervalSince(now)
        if d > 0 { return "Starts in \(clock(d))" }
        if d > -60 { return "Starting now" }
        return "Started \(Int(-d / 60)) min ago"
    }

    var body: some View {
        ZStack {
            OverlayBackdrop(colors: [Color(red: 0.05, green: 0.07, blue: 0.16), Color(red: 0.10, green: 0.22, blue: 0.46)], glass: glass)
            VStack(spacing: 22) {
                AnimatedDoodle(kind: item.isReminder ? .checklist : .calendar, size: 180)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(countdown(ctx.date))
                        .font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
                        .opacity(0.8)
                }
                Text(item.title)
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center).lineLimit(3)
                Text(timeText).font(.title2).opacity(0.8)
                if let loc = item.location, item.link == nil || !loc.contains("http") {
                    Label(loc, systemImage: "mappin.and.ellipse").font(.title3).opacity(0.7).lineLimit(2)
                }
                HStack(spacing: 14) {
                    if item.link != nil {
                        Button("Join meeting") { manager.join() }
                            .overlayButton(glass: glass, prominent: true)
                            .keyboardShortcut(.defaultAction)
                    }
                    Button("Snooze 1 min") { manager.snooze(until: Date().addingTimeInterval(60)) }
                        .overlayButton(glass: glass)
                    Button("Snooze 5 min") { manager.snooze(until: Date().addingTimeInterval(300)) }
                        .overlayButton(glass: glass)
                    if item.start.timeIntervalSinceNow > 30 {
                        Button("Remind me at start") { manager.snooze(until: item.start) }
                            .overlayButton(glass: glass)
                    }
                    Button("Dismiss") { manager.dismiss() }
                        .overlayButton(glass: glass, prominent: item.link == nil)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.top, 14)
                if let plan = item.join {
                    Text("\(JoinLauncher.describe(plan)) · Return to join · Esc to dismiss").font(.footnote).opacity(0.5)
                } else {
                    Text("Esc to dismiss").font(.footnote).opacity(0.5)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 70).padding(.vertical, 54)
            .overlayCard(glass: glass)
            .padding(40)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .environment(\.controlActiveState, .key)   // keep buttons bright on every display
    }

    private var timeText: String {
        let start = item.start.formatted(date: .omitted, time: .shortened)
        if let end = item.end { return "\(start) – \(end.formatted(date: .omitted, time: .shortened))" }
        return "Due \(start)"
    }
}

/// Opens a meeting link the way the user's rule says: default app, a chosen app, or a browser and profile.
enum JoinLauncher {
    static func open(_ plan: JoinPlan) {
        let url = plan.link
        guard let rule = plan.rule else { NSWorkspace.shared.open(url); return }
        switch rule.openWith {
        case .systemDefault:
            NSWorkspace.shared.open(url)
        case .app:
            openIn(rule.appBundleID, url)
        case .browser:
            let profile = rule.browserProfile.trimmingCharacters(in: .whitespaces)
            if profile.isEmpty || rule.browserBundleID.isEmpty { openIn(rule.browserBundleID, url); return }
            // Chrome-style browsers pick a profile from a launch argument. "open -n" hands it to the
            // already-running browser, which opens the link in a window for that profile.
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = ["-n", "-b", rule.browserBundleID, "--args", "--profile-directory=\(profile)", url.absoluteString]
            do { try p.run() } catch { openIn(rule.browserBundleID, url) }
        }
    }

    /// Opens the link in a specific app, or the default app if that one isn't installed.
    static func openIn(_ bundleID: String, _ url: URL) {
        guard !bundleID.isEmpty, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// A short line for the alert and Settings, e.g. "Opens in Google Chrome (Work)".
    static func describe(_ plan: JoinPlan) -> String {
        guard let rule = plan.rule else { return "\(plan.provider.name) link · opens in your default app" }
        switch rule.openWith {
        case .systemDefault: return "\(plan.provider.name) link · opens in your default app (\(rule.name))"
        case .app: return "Opens in \(appLabel(rule.appBundleID)) (\(rule.name))"
        case .browser:
            var where_ = appLabel(rule.browserBundleID)
            if !rule.browserProfile.isEmpty {
                let name = BrowserProfiles.list(rule.browserBundleID).first { $0.folder == rule.browserProfile }?.name ?? rule.browserProfile
                where_ += ", \(name) profile"
            }
            return "Opens in \(where_) (\(rule.name))"
        }
    }

    static func appLabel(_ bundleID: String) -> String {
        bundleID.isEmpty ? "your default app" : Sensors.appName(bundleID)
    }
}

/// Finds the profiles of Chrome-style browsers by reading the browser's own "Local State" file.
enum BrowserProfiles {
    struct Profile: Hashable { var folder: String; var name: String }

    /// Where each Chromium-based browser keeps its data, under ~/Library/Application Support.
    private static let dataFolders: [String: String] = [
        "com.google.Chrome": "Google/Chrome",
        "com.google.Chrome.beta": "Google/Chrome Beta",
        "com.google.Chrome.dev": "Google/Chrome Dev",
        "com.google.Chrome.canary": "Google/Chrome Canary",
        "org.chromium.Chromium": "Chromium",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.brave.Browser": "BraveSoftware/Brave-Browser",
        "com.vivaldi.Vivaldi": "Vivaldi",
    ]

    static func supportsProfiles(_ bundleID: String) -> Bool { dataFolders[bundleID] != nil }

    static func list(_ bundleID: String) -> [Profile] {
        guard let folder = dataFolders[bundleID] else { return [] }
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(folder)/Local State")
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [] }
        return cache.map { key, value in
            Profile(folder: key, name: ((value as? [String: Any])?["name"] as? String) ?? key)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Every app that can open web links, e.g. Safari, Chrome, Arc, Firefox.
    static func browsers() -> [String] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        var ids: [String] = []
        for app in NSWorkspace.shared.urlsForApplications(toOpen: probe) {
            if let id = Bundle(url: app)?.bundleIdentifier, !ids.contains(id) { ids.append(id) }
        }
        return ids
    }
}
