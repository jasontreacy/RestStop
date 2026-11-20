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
    var link: URL?
    var isReminder = false
}

/// Shows a full-screen alert shortly before a calendar event (or when a reminder is due).
final class AlertManager: ObservableObject {
    @Published private(set) var current: AlertItem?
    private var handled: Set<String> = []
    private var snoozed: [String: Date] = [:]
    private var shownAt = Date()
    private var glass = true
    private let overlay = OverlayController(level: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1))

    static func meetingLink(in texts: [String?]) -> URL? {
        let pattern = #"https?://[^\s<>"']*(zoom\.us|meet\.google\.com|teams\.microsoft\.com|teams\.live\.com|webex\.com|whereby\.com|gotomeeting\.com|gotomeet\.me|chime\.aws|around\.co|meet\.jit\.si|bluejeans\.com)[^\s<>"']*"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        for t in texts.compactMap({ $0 }) {
            if let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range, in: t) {
                return URL(string: String(t[r]))
            }
        }
        return nil
    }

    private func candidates(_ s: Settings) -> [AlertItem] {
        let cal = CalendarService.shared
        var out: [AlertItem] = cal.events.compactMap { e in
            guard !s.alertExcludedCalendars.contains(e.calendar.calendarIdentifier),
                  !s.alertAttendeesOnly || e.hasAttendees else { return nil }
            return AlertItem(key: "\(e.eventIdentifier ?? e.title ?? "")@\(e.startDate.timeIntervalSince1970)",
                             title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                             location: e.location.flatMap { $0.isEmpty ? nil : $0 },
                             link: Self.meetingLink(in: [e.url?.absoluteString, e.location, e.notes]))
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
                       location: "This is a test alert", link: nil), sound: true)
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
        if let url = current?.link { NSWorkspace.shared.open(url) }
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
                Text(item.link != nil ? "Return to join · Esc to dismiss" : "Esc to dismiss").font(.footnote).opacity(0.5)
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
