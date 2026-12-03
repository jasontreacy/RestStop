import AppKit
import Combine
import EventKit
import ServiceManagement
import SwiftUI

/// A labelled number with − / + buttons.
struct Num: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0
    var unit = "min"

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}

/// Which Settings tab is showing, so the menu and the tour can open Settings at the right place.
final class SettingsNav: ObservableObject {
    static let tabs = ["breaks", "smart", "alerts", "join", "reminders", "shortcuts", "devices", "general"]
    @Published var tab = "breaks"
}

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var engine: BreakEngine
    @ObservedObject var sync: SyncService
    @ObservedObject var nav: SettingsNav
    @ObservedObject var calendar = CalendarService.shared
    let alerts: AlertManager
    let showTour: () -> Void

    var body: some View {
        TabView(selection: $nav.tab) {
            breaks.tabItem { Label("Breaks", systemImage: "eye") }.tag("breaks")
            smartPause.tabItem { Label("Smart Pause", systemImage: "pause.circle") }.tag("smart")
            meetingAlerts.tabItem { Label("Meeting Alerts", systemImage: "calendar.badge.clock") }.tag("alerts")
            JoinRulesTab(store: store).tabItem { Label("Join", systemImage: "video") }.tag("join")
            reminders.tabItem { Label("Reminders", systemImage: "figure.stand") }.tag("reminders")
            shortcuts.tabItem { Label("Shortcuts", systemImage: "keyboard") }.tag("shortcuts")
            devices.tabItem { Label("Devices", systemImage: "laptopcomputer.and.iphone") }.tag("devices")
            general.tabItem { Label("General", systemImage: "gearshape") }.tag("general")
        }
        .frame(width: 720, height: 600)
    }

    // MARK: Breaks

    private var breaks: some View {
        Form {
            Section("Short breaks") {
                Num(title: "Work for", value: $store.s.workMinutes, range: 1...180)
                Num(title: "Then rest for", value: $store.s.breakSeconds, range: 5...600, step: 5, unit: "sec")
                TextField("Message", text: $store.s.breakMessage)
            }
            Section("Long breaks") {
                Toggle("Take a longer break every few breaks", isOn: $store.s.longBreaksEnabled)
                if store.s.longBreaksEnabled {
                    Stepper("Every \(store.s.longBreakEvery) breaks is a long one", value: $store.s.longBreakEvery, in: 2...10)
                    Num(title: "Long break lasts", value: $store.s.longBreakMinutes, range: 1...60)
                    TextField("Message", text: $store.s.longBreakMessage)
                }
            }
            Section("Before and during a break") {
                Num(title: "Heads-up before a break (0 = none)", value: $store.s.warningSeconds, range: 0...120, step: 5, unit: "sec")
                Toggle("Let me skip or snooze a break", isOn: $store.s.allowSkip)
                if store.s.allowSkip {
                    Num(title: "Show the Skip button after", value: $store.s.skipDelaySeconds, range: 0...60, unit: "sec")
                    Num(title: "Snooze postpones by", value: $store.s.snoozeMinutes, range: 1...60)
                }
                Toggle("Play a sound when a break starts and ends", isOn: $store.s.playSounds)
                Picker("Look", selection: $store.s.overlayGlass) {
                    Text("Glass (see-through)").tag(true)
                    Text("Solid color").tag(false)
                }
                Picker("Tint color", selection: $store.s.theme) {
                    ForEach(Theme.names, id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
            Section {
                Button("Preview a break now") { engine.startBreak(long: false, remote: true) }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Smart pause

    @State private var micNow: [String] = []
    private let micTimer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    private var smartPause: some View {
        Form {
            Section {
                Toggle("While the camera is on", isOn: $store.s.pauseOnCamera)
                Toggle("While an app is using the microphone", isOn: $store.s.pauseOnMic)
                Toggle("During calendar events", isOn: Binding(
                    get: { store.s.pauseOnCalendar },
                    set: { store.s.pauseOnCalendar = $0; if $0 && !calendar.eventsAuthorized { calendar.requestEvents() } }))
                if store.s.pauseOnCalendar {
                    Toggle("Only events with other people invited", isOn: $store.s.calendarAttendeesOnly)
                    if !calendar.eventsAuthorized { calendarWarning }
                }
                Toggle("While something keeps the screen awake (video, slideshow)", isOn: $store.s.pauseOnVideo)
            } header: { Text("Hold breaks off") } footer: {
                Text("Breaks never interrupt a meeting. The timer freezes and picks up again afterwards.")
            }

            if store.s.pauseOnMic {
                Section {
                    let active = micNow.filter { !Sensors.isIgnored($0, store.s.micIgnored) }
                    if active.isEmpty {
                        Text("Nothing that counts as a call is using the microphone right now.").foregroundStyle(.secondary)
                    }
                    ForEach(active, id: \.self) { app in
                        HStack {
                            Image(systemName: "mic.fill").foregroundStyle(.orange)
                            Text(Sensors.appName(app))
                            Spacer()
                            Button("Ignore this app") { store.s.micIgnored.append(app) }
                        }
                    }
                    ForEach(store.s.micIgnored, id: \.self) { app in
                        HStack {
                            Text(app).foregroundStyle(.secondary).font(.callout)
                            Spacer()
                            Button("Remove") { store.s.micIgnored.removeAll { $0 == app } }.controlSize(.small)
                        }
                    }
                } header: { Text("Microphone apps") } footer: {
                    Text("Apps that keep the microphone open all day (dictation, recorders) are ignored so they don't block breaks forever.")
                }
            }

            Section("Also hold off while one of these apps is in front") {
                ForEach(store.s.pauseApps, id: \.self) { app in
                    HStack {
                        Text(Sensors.appName(app))
                        Spacer()
                        Button("Remove") { store.s.pauseApps.removeAll { $0 == app } }.controlSize(.small)
                    }
                }
                Menu("Add an open app…") {
                    ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil },
                            id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier!) {
                            if !store.s.pauseApps.contains(app.bundleIdentifier!) { store.s.pauseApps.append(app.bundleIdentifier!) }
                        }
                    }
                }
            }

            Section("Timing") {
                Toggle("Wait until I stop typing or dragging before a break", isOn: $store.s.deferWhileTyping)
                Num(title: "After a meeting, wait at least", value: $store.s.cooldownSeconds, range: 0...600, step: 15, unit: "sec")
                Num(title: "Restart the timer after I'm away for", value: $store.s.idleResetMinutes, range: 1...30)
            }
        }
        .formStyle(.grouped)
        .onAppear { micNow = Sensors.micApps() }
        .onReceive(micTimer) { _ in micNow = Sensors.micApps() }
    }

    private var calendarWarning: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text("RestStop needs access to your calendar.")
            Spacer()
            Button("Allow…") { calendar.requestOrOpenSettings() }
        }
    }

    // MARK: Meeting alerts

    private var meetingAlerts: some View {
        Form {
            Section {
                Toggle("Show a full-screen alert before calendar events", isOn: Binding(
                    get: { store.s.alertsEnabled },
                    set: { store.s.alertsEnabled = $0; if $0 && !calendar.eventsAuthorized { calendar.requestEvents() } }))
                if store.s.alertsEnabled && !calendar.eventsAuthorized { calendarWarning }
            } footer: {
                Text("The alert covers the whole screen so you can't miss it, with a Join button when the event has a Zoom, Meet, Teams or similar link. Choose which app or browser opens each meeting in the Join tab.")
            }
            if store.s.alertsEnabled {
                Section("When") {
                    Num(title: "Alert this long before the start", value: $store.s.alertLeadMinutes, range: 0...30)
                    Num(title: "Close the alert by itself after (0 = never)", value: $store.s.alertAutoCloseMinutes, range: 0...60)
                    Toggle("Only events with other people invited", isOn: $store.s.alertAttendeesOnly)
                    Toggle("Play a sound", isOn: $store.s.alertSound)
                    Toggle("Show my next event in the menu", isOn: $store.s.showNextEventInMenu)
                }
                Section("Reminders") {
                    Toggle("Also alert when a reminder with a time is due", isOn: Binding(
                        get: { store.s.alertReminders },
                        set: { store.s.alertReminders = $0; if $0 && !calendar.remindersAuthorized { calendar.requestReminders() } }))
                }
                if calendar.eventsAuthorized {
                    Section("Calendars") {
                        ForEach(calendar.store.calendars(for: .event).sorted { $0.title < $1.title }, id: \.calendarIdentifier) { cal in
                            Toggle(isOn: Binding(
                                get: { !store.s.alertExcludedCalendars.contains(cal.calendarIdentifier) },
                                set: { on in
                                    store.s.alertExcludedCalendars.removeAll { $0 == cal.calendarIdentifier }
                                    if !on { store.s.alertExcludedCalendars.append(cal.calendarIdentifier) }
                                })) {
                                HStack {
                                    Circle().fill(Color(nsColor: cal.color)).frame(width: 9, height: 9)
                                    Text(cal.title)
                                    Text(cal.source.title).foregroundStyle(.secondary).font(.callout)
                                }
                            }
                        }
                    }
                }
            }
            Section { Button("Show a test alert") { alerts.showTest() } }
        }
        .formStyle(.grouped)
    }

    // MARK: Blink and posture

    private var reminders: some View {
        Form {
            Section("Blink") {
                Toggle("Remind me to blink", isOn: $store.s.blinkEnabled)
                if store.s.blinkEnabled {
                    Num(title: "Every", value: $store.s.blinkMinutes, range: 1...120)
                    TextField("Text", text: $store.s.blinkText)
                }
            }
            Section("Posture") {
                Toggle("Remind me to check my posture", isOn: $store.s.postureEnabled)
                if store.s.postureEnabled {
                    Num(title: "Every", value: $store.s.postureMinutes, range: 1...240)
                    Picker("Show", selection: $store.s.postureVaried) {
                        Text("A different tip each time").tag(true)
                        Text("The same message").tag(false)
                    }
                    if !store.s.postureVaried {
                        TextField("Message", text: $store.s.postureText)
                    }
                }
            }
            if store.s.postureEnabled && store.s.postureVaried {
                Section {
                    ForEach(store.s.postureTips.indices, id: \.self) { i in
                        HStack {
                            TextField("Tip", text: Binding(
                                get: { store.s.postureTips.indices.contains(i) ? store.s.postureTips[i] : "" },
                                set: { if store.s.postureTips.indices.contains(i) { store.s.postureTips[i] = $0 } }))
                                .labelsHidden()
                            Button { store.s.postureTips.remove(at: i) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help("Remove this tip")
                        }
                    }
                    HStack {
                        Button("Add a tip") { store.s.postureTips.append("") }
                        Spacer()
                        Button("Restore the built-in tips") { store.s.postureTips = Settings.defaultPostureTips }
                    }
                } header: { Text("Posture tips") } footer: {
                    Text("RestStop cycles through these, one per reminder. Keep them short so they fit the pop-up.")
                }
            }
            Section {
                Num(title: "Stay on screen for", value: $store.s.reminderSeconds, range: 1...15, unit: "sec")
                Toggle("Play a soft sound", isOn: $store.s.reminderSound)
                Button("Show an example") { engine.showReminder?("figure.stand", engine.nextPostureTip()) }
            } footer: {
                Text("These are small pop-ups at the top of the screen. They don't take over the screen or steal your typing, and they stay quiet during meetings.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        Form {
            Section {
                ForEach(HotkeyAction.all) { a in
                    HotkeyRow(action: a.id, title: a.title, store: store)
                }
            } footer: {
                Text("These work from any app. Click a shortcut, then press the new keys (include ⌘, ⌥ or ⌃). Esc cancels.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Devices

    @State private var codeEntry = ""

    private var devices: some View {
        Form {
            Section {
                Toggle("Pair this Mac with my other Macs", isOn: $sync.enabled)
            } footer: {
                Text("Paired Macs share these settings and take breaks together. Works between Macs on the same Wi-Fi or network; macOS will ask once to allow finding devices on your local network. Up to \(SyncService.maxPeers) devices.")
            }
            if sync.enabled {
                Section("This Mac: \(sync.deviceName)") {
                    if let code = sync.pairingCode {
                        HStack {
                            Text(code).font(.system(size: 34, weight: .semibold, design: .monospaced)).kerning(6).textSelection(.enabled)
                            Spacer()
                            Text("Type this on the other Mac\nwithin 2 minutes").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                        }
                    } else {
                        Button("Show a pairing code") { sync.makeCode() }
                            .disabled(sync.peers.count >= SyncService.maxPeers)
                    }
                    HStack {
                        TextField("Code from the other Mac", text: $codeEntry).frame(maxWidth: 220)
                        Button("Pair") { sync.pair(code: codeEntry); codeEntry = "" }
                            .disabled(codeEntry.filter(\.isNumber).count != 6)
                        Spacer()
                        Text("\(sync.nearby) nearby").foregroundStyle(.secondary).font(.callout)
                    }
                    if !sync.status.isEmpty { Text(sync.status).foregroundStyle(.secondary) }
                }
                Section("Paired devices (\(sync.peers.count) of \(SyncService.maxPeers))") {
                    if sync.peers.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                    ForEach(sync.peers) { peer in
                        HStack {
                            Circle().fill(sync.online.contains(peer.id) ? .green : .gray).frame(width: 9, height: 9)
                            Text(peer.name)
                            Text(sync.online.contains(peer.id) ? "connected" : "not reachable right now").foregroundStyle(.secondary).font(.callout)
                            Spacer()
                            Button("Unpair") { sync.unpair(peer) }.controlSize(.small)
                        }
                    }
                }
                Section {
                    Toggle("Take breaks, pause and skip together on all paired Macs", isOn: $store.s.syncTimers)
                } footer: {
                    Text("A Mac only joins a break if someone is actually using it and it isn't in a meeting.")
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: General

    @State private var loginOn = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var confirmReset = false

    private var general: some View {
        Form {
            Section {
                Toggle("Open RestStop when I log in", isOn: Binding(
                    get: { loginOn },
                    set: { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = ""
                        } catch { loginError = error.localizedDescription }
                        loginOn = SMAppService.mainApp.status == .enabled
                    }))
                if !loginError.isEmpty { Text(loginError).foregroundStyle(.red).font(.callout) }
                Toggle("Show the countdown in the menu bar", isOn: $store.s.showCountdownInMenuBar)
            }
            Section("Working hours") {
                Toggle("Only run breaks during set hours", isOn: $store.s.hoursEnabled)
                if store.s.hoursEnabled {
                    DatePicker("From", selection: minutesBinding($store.s.hoursStart), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: minutesBinding($store.s.hoursEnd), displayedComponents: .hourAndMinute)
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            let on = store.s.hoursDays.contains(day)
                            Button(Calendar.current.veryShortWeekdaySymbols[day - 1]) {
                                if on { store.s.hoursDays.removeAll { $0 == day } } else { store.s.hoursDays.append(day) }
                            }
                            .buttonStyle(.bordered)
                            .tint(on ? .accentColor : .gray)
                        }
                    }
                }
            }
            Section {
                Button("Take the tour again") { showTour() }
                Button("Reset all settings to defaults…") { confirmReset = true }
            } footer: {
                Text("RestStop is your own app: no account, no subscription, no data sent anywhere.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset every RestStop setting?", isPresented: $confirmReset) {
            Button("Reset all settings", role: .destructive) { store.s = Settings() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This puts every setting back to how it started, including your Join rules, posture tips and shortcuts. Paired Macs follow. It can't be undone.")
        }
    }

    private func minutesBinding(_ m: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: m.wrappedValue / 60, minute: m.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                m.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}

/// One row in the Shortcuts tab: click, then press the keys.
struct HotkeyRow: View {
    let action: String
    let title: String
    @ObservedObject var store: SettingsStore
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button(recording ? "Press keys…" : (store.s.hotkeys[action]?.label ?? "Click to set")) {
                recording ? stop() : start()
            }
            .frame(minWidth: 110)
            if store.s.hotkeys[action] != nil && !recording {
                Button { store.s.hotkeys[action] = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove this shortcut")
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private func start() {
        HotkeyCenter.shared.suspend()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !f.intersection([.command, .option, .control]).isEmpty else { NSSound.beep(); return nil }
            store.s.hotkeys[action] = Hotkey(keyCode: UInt32(e.keyCode), mods: HotkeyCenter.carbonMods(f), label: HotkeyCenter.label(e))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotkeyCenter.shared.resume()
    }
}
