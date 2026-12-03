import AppKit
import SwiftUI

/// The optional tour. Five short pages, and every switch on them is the real setting, so by the
/// last page RestStop is set up. Shown once on first launch and again from Settings › General.
struct TourView: View {
    static let pageCount = 5
    static let size = NSSize(width: 580, height: 640)

    @ObservedObject var store: SettingsStore
    let engine: BreakEngine
    @ObservedObject var calendar = CalendarService.shared
    let alerts: AlertManager
    let openSettings: (String) -> Void
    let close: () -> Void
    @State var page = 0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: welcome
                case 1: breaks
                case 2: meetings
                case 3: reminders
                default: tips
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            HStack {
                if page == 0 {
                    Button("Skip the tour", action: close)
                } else {
                    Button("Back") { page -= 1 }
                }
                Spacer()
                HStack(spacing: 7) {
                    ForEach(0..<Self.pageCount, id: \.self) { i in
                        Circle().fill(i == page ? Color.accentColor : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityLabel("Page \(page + 1) of \(Self.pageCount)")
                Spacer()
                if page < Self.pageCount - 1 {
                    Button("Next") { page += 1 }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Done", action: close).keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// The top of every page: a character, a title and one sentence.
    private func heading(_ kind: DoodleKind, _ title: String, _ lead: String) -> some View {
        VStack(spacing: 10) {
            AnimatedDoodle(kind: kind, size: 84)
            Text(title).font(.system(size: 26, weight: .bold, design: .rounded))
            Text(lead).font(.title3).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 40).padding(.top, 26).padding(.bottom, 6)
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            heading(.eyes, "Welcome to RestStop", "It lives in your menu bar as a pair of eyes and looks after you while you work.")
            Form {
                Section {
                    Label("Short screen breaks, so your eyes get a rest", systemImage: "eye")
                    Label("A full-screen alert before meetings, with a Join button", systemImage: "calendar.badge.clock")
                    Label("Gentle blink and posture reminders", systemImage: "figure.stand")
                } footer: {
                    Text("This tour takes about a minute. The switches on the next pages are the real settings, so you can set RestStop up as you go. You can take it again from Settings › General.")
                }
            }
            .formStyle(.grouped)
        }
    }

    private var breaks: some View {
        VStack(spacing: 0) {
            heading(.mug, "Screen breaks", "Work for a while, then the screen frosts over for a short rest.")
            Form {
                Section {
                    Num(title: "Work for", value: $store.s.workMinutes, range: 1...180)
                    Num(title: "Then rest for", value: $store.s.breakSeconds, range: 5...600, step: 5, unit: "sec")
                    Button("Preview a break now") { engine.startBreak(long: false, remote: true) }
                } footer: {
                    Text("A small heads-up appears first with Start now, Snooze and Skip. During a break, Esc skips it. Breaks hold off by themselves while your camera or microphone is in use, and the timer starts over when you've been away.")
                }
            }
            .formStyle(.grouped)
        }
    }

    private var meetings: some View {
        VStack(spacing: 0) {
            heading(.calendar, "Meetings", "An alert you can't miss, and a Join button that opens the right app.")
            Form {
                Section {
                    Toggle("Show a full-screen alert before calendar events", isOn: Binding(
                        get: { store.s.alertsEnabled },
                        set: { store.s.alertsEnabled = $0; if $0 && !calendar.eventsAuthorized { calendar.requestEvents() } }))
                    if store.s.alertsEnabled && !calendar.eventsAuthorized {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                            Text("RestStop needs access to your calendar.")
                            Spacer()
                            Button("Allow…") { calendar.requestOrOpenSettings() }
                        }
                    }
                    Button("Show a test alert") { alerts.showTest() }
                }
                Section {
                    Button("Set up Join rules…") { openSettings("join") }
                } footer: {
                    Text("Join rules decide which app or browser opens each meeting. For example: one client's Zoom calls in the Zoom app, another client's Teams calls in Chrome with that client's profile. Rules are checked from the top and the first one that fits wins.")
                }
            }
            .formStyle(.grouped)
        }
    }

    private var reminders: some View {
        VStack(spacing: 0) {
            heading(.giraffe, "Blink and posture", "Small pop-ups at the top of the screen. They never take over or steal your typing.")
            Form {
                Section {
                    Toggle("Remind me to blink", isOn: $store.s.blinkEnabled)
                    Toggle("Remind me to check my posture", isOn: $store.s.postureEnabled)
                    Button("Show an example") { engine.showReminder?("figure.stand", engine.nextPostureTip()) }
                } footer: {
                    Text("Posture reminders show a different tip each time. You can edit the tips, and how often they appear, in Settings › Reminders.")
                }
            }
            .formStyle(.grouped)
        }
    }

    private var tips: some View {
        VStack(spacing: 0) {
            heading(.checklist, "Power tips", "Everything also works from the keyboard and the menu bar.")
            Form {
                Section {
                    ForEach(HotkeyAction.all.filter { store.s.hotkeys[$0.id] != nil }) { a in
                        HStack {
                            Text(a.title)
                            Spacer()
                            Text(store.s.hotkeys[a.id]?.label ?? "").foregroundStyle(.secondary).monospaced()
                        }
                    }
                } header: {
                    Text("Keyboard shortcuts (they work from any app)")
                } footer: {
                    Text("Change them, or add ones for a long break and for Settings, in Settings › Shortcuts.")
                }
                Section {
                    Button("Open Settings") { openSettings("breaks") }
                } footer: {
                    Text("Click the eyes in the menu bar to pause breaks, join your next meeting or switch reminders on and off. Can't see the eyes? Open RestStop again from Applications and Settings appears.")
                }
            }
            .formStyle(.grouped)
        }
    }
}
