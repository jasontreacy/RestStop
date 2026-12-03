import AppKit
import Combine
import SwiftUI

@main
enum Main {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-icon"), args.count > i + 1 {
            exit(renderAppIcon(to: args[i + 1]) ? 0 : 1)   // used by build.sh to draw the app icon
        }
        if let i = args.firstIndex(of: "--render-sheet"), args.count > i + 1 {
            exit(renderDoodleSheet(to: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--sync-test"), args.count > i + 2 {
            SyncSelfTest.run(profile: args[i + 1], code: args[i + 2])   // developer check, no windows
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = SettingsStore()
    lazy var engine = BreakEngine(store: store)
    let alerts = AlertManager()
    let sync = SyncService()
    let breakOverlay = OverlayController(level: .screenSaver)
    let warning = WarningPanel()
    let toast = ReminderToast()
    let nav = SettingsNav()
    var statusItem: NSStatusItem!
    var settingsWindow: NSWindow?
    var tourWindow: NSWindow?
    var registeredHotkeys: [String: Hotkey]?
    var bag = Set<AnyCancellable>()
    var pushWork: DispatchWorkItem?
    var shownMood: MenuIcon.Mood?

    func applicationDidFinishLaunching(_ note: Notification) {
        let me = NSRunningApplication.current
        if NSRunningApplication.runningApplications(withBundleIdentifier: me.bundleIdentifier ?? "local.reststop")
            .contains(where: { $0.processIdentifier != me.processIdentifier }) {
            NSApp.terminate(nil)   // already running
            return
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        engine.showBreak = { [unowned self] in breakOverlay.show { BreakView(engine: self.engine, store: self.store) } }
        engine.hideBreak = { [unowned self] in breakOverlay.hide() }
        engine.showWarning = { [unowned self] in warning.show(engine: engine, store: store) }
        engine.hideWarning = { [unowned self] in warning.hide() }
        engine.showReminder = { [unowned self] symbol, text in
            toast.show(symbol: symbol, text: text, seconds: store.s.reminderSeconds, sound: store.s.reminderSound)
        }
        engine.alertShowing = { [unowned self] in alerts.current != nil }
        alerts.onClose = { [unowned self] joined in
            // Don't drop a break on someone who has just answered a meeting alert.
            let wait = store.s.cooldownSeconds
            engine.holdOff(joined ? max(wait, 60) : min(wait, 15))
        }
        engine.broadcast = { [unowned self] name, value in if store.s.syncTimers { sync.sendEvent(name, value) } }

        sync.settingsProvider = { [unowned self] in (store.encoded, store.modifiedAt) }
        sync.onSettings = { [unowned self] data, at in store.applyRemote(data, modifiedAt: at) }
        sync.onEvent = { [unowned self] name, value in if store.s.syncTimers { engine.applyRemote(name, value) } }

        store.onChange = { [unowned self] in
            engine.settingsChanged()
            registerHotkeys()
            updateStatus()
        }
        store.onLocalChange = { [unowned self] in
            pushWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.sync.pushSettings() }
            pushWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
        }

        engine.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.updateStatus() }.store(in: &bag)

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.engine.locked = true }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.engine.locked = false }

        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let s = self.store.s
            if s.alertsEnabled || s.pauseOnCalendar {
                CalendarService.shared.refreshIfNeeded(wantReminders: s.alertsEnabled && s.alertReminders)
            }
            self.alerts.tick(s)
        }
        RunLoop.main.add(t, forMode: .common)

        registerHotkeys()
        engine.start()
        sync.start()
        updateStatus()

        if !runDemo(CommandLine.arguments), !UserDefaults.standard.bool(forKey: "tourOffered") {
            // First launch (or first launch since the tour was added): offer the tour once.
            UserDefaults.standard.set(true, forKey: "tourOffered")
            openTour()
        }
    }

    /// Developer switches that show one piece of RestStop straight away, e.g. `--demo-settings join`.
    /// The build check on GitHub uses them to take a picture of every screen. Returns true if one was given.
    private func runDemo(_ args: [String]) -> Bool {
        /// The word after a switch, if there is one: the tab in "--demo-settings join".
        func value(after flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), args.count > i + 1, !args[i + 1].hasPrefix("--") else { return nil }
            return args[i + 1]
        }
        func soon(_ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work) }

        if args.contains("--demo-break") {
            soon { self.engine.startBreak(long: false, remote: true) }
        } else if args.contains("--demo-alert") {
            soon { self.alerts.showTest() }
        } else if args.contains("--demo-join-alert") {
            soon {
                guard let link = URL(string: "https://zoom.us/j/123456789") else { return }
                self.alerts.showTest(join: JoinPlan(link: link, provider: MeetingProvider.defaults[0], rule: nil))
            }
        } else if args.contains("--demo-warning") {
            soon { self.warning.show(engine: self.engine, store: self.store) }
        } else if args.contains("--demo-reminder") {
            soon { self.engine.showReminder?("figure.stand", self.engine.nextPostureTip()) }
        } else if args.contains("--demo-menu") {
            soon { self.statusItem.button?.performClick(nil) }
        } else if args.contains("--demo-tour") {
            openTour(page: value(after: "--demo-tour").flatMap { Int($0) } ?? 0)
        } else if args.contains("--demo-rule") {
            showSettings(tab: "join")   // JoinRulesTab sees the same switch and opens its rule sheet
        } else if args.contains("--demo-settings") {
            showSettings(tab: value(after: "--demo-settings"))
        } else {
            return false
        }
        return true
    }

    /// Opening RestStop again while it's running shows Settings. Handy if the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func registerHotkeys() {
        guard registeredHotkeys != store.s.hotkeys else { return }   // settings change often; shortcuts rarely
        registeredHotkeys = store.s.hotkeys
        let actions: [String: () -> Void] = [
            "breakNow": { [unowned self] in engine.startBreak(long: false, remote: false) },
            "longBreakNow": { [unowned self] in engine.startBreak(long: true, remote: false) },
            "togglePause": { [unowned self] in engine.togglePause() },
            "skip": { [unowned self] in engine.skip(remote: false) },
            "snooze": { [unowned self] in engine.snooze(remote: false) },
            "settings": { [unowned self] in openSettings() },
        ]
        HotkeyCenter.shared.set(store.s.hotkeys.compactMap { name, key in actions[name].map { (key, $0) } })
    }

    // MARK: Menu bar

    func updateStatus() {
        guard let button = statusItem?.button else { return }
        let mood: MenuIcon.Mood
        var text = ""
        switch engine.phase {
        case .working: mood = .open; text = clock(engine.remaining)
        case .onBreak: mood = .happy; text = clock(engine.breakRemaining)
        case .manualPause, .smartPause: mood = .flat
        case .away, .offHours: mood = .asleep
        }
        if mood != shownMood {
            shownMood = mood
            button.image = MenuIcon.image(mood)
        }
        button.imagePosition = .imageLeading
        let shown = store.s.showCountdownInMenuBar && !text.isEmpty ? " " + text : ""
        button.attributedTitle = NSAttributedString(string: shown, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)])
        button.toolTip = engine.statusLine
    }

    var menuJoinPlan: JoinPlan?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ action: Selector?, icon: String? = nil, key: String = "", tag: Int = 0, on: Bool? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.tag = tag
            if let icon { item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
            if let on { item.state = on ? .on : .off }
            menu.addItem(item)
            return item
        }
        func header(_ title: String) { menu.addItem(.sectionHeader(title: title)) }
        let s = store.s

        // Status: what RestStop is doing right now.
        let status = NSMenuItem(title: engine.statusLine, action: nil, keyEquivalent: "")
        status.attributedTitle = NSAttributedString(string: engine.statusLine, attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.systemFontSize + 1).withWeight(.semibold)])
        status.image = NSImage(systemSymbolName: statusSymbol, accessibilityDescription: nil)
        menu.addItem(status)

        // Breaks
        menu.addItem(.separator())
        header("Breaks")
        if engine.phase == .onBreak {
            add("End Break", #selector(skipBreak), icon: "xmark.circle")
        } else {
            add("Take a Break Now", #selector(breakNow), icon: "eye")
            add("Take a Long Break", #selector(longBreakNow), icon: "figure.walk")
            add("Skip the Next Break", #selector(skipBreak), icon: "forward")
        }
        if engine.phase == .manualPause {
            add("Resume Breaks", #selector(resumeBreaks), icon: "play")
        } else {
            let sub = NSMenu()
            for (title, minutes) in [("For 30 Minutes", 30), ("For 1 Hour", 60), ("For 2 Hours", 120), ("Until I Resume", 0)] {
                let item = NSMenuItem(title: title, action: #selector(pauseBreaks(_:)), keyEquivalent: "")
                item.target = self
                item.tag = minutes
                sub.addItem(item)
            }
            add("Pause Breaks", nil, icon: "pause").submenu = sub
        }

        // Meetings: the one you're in or about to be in, and Join if it has a link (opened by the user's Join rules).
        menuJoinPlan = nil
        if s.alertsEnabled {
            menu.addItem(.separator())
            header("Meetings")
            let now = Date()
            let cal = CalendarService.shared
            let shown = cal.events.filter { !s.alertExcludedCalendars.contains($0.calendar?.calendarIdentifier ?? "") }
            if !cal.eventsAuthorized {
                add("Allow Calendar Access…", #selector(allowCalendar), icon: "exclamationmark.triangle")
            } else if let e = MeetingPicker.forMenu(shown, now: now, start: { $0.startDate }, end: { $0.endDate }) {
                let day = Calendar.current.isDateInToday(e.startDate) ? "" : "Tomorrow "
                let when = e.startDate <= now ? "Now" : "\(day)\(e.startDate.formatted(date: .omitted, time: .shortened))"
                if s.showNextEventInMenu { add("\(when): \(e.title ?? "Event")", nil, icon: "calendar") }
                if let plan = AlertManager.plan(for: e, s) {
                    menuJoinPlan = plan
                    add("Join \(plan.provider.name) Meeting", #selector(joinNext), icon: "video", key: "j").toolTip = JoinLauncher.describe(plan)
                } else if !s.showNextEventInMenu {
                    add("No meeting link to join", nil, icon: "calendar")
                }
            } else {
                add("No more meetings today", nil, icon: "calendar")
            }
        }

        // Quick switches for the things people turn on and off most.
        menu.addItem(.separator())
        header("Reminders")
        add("Meeting Alerts", #selector(toggleAlerts), on: s.alertsEnabled)
        add("Blink Reminders", #selector(toggleBlink), on: s.blinkEnabled)
        add("Posture Tips", #selector(togglePosture), on: s.postureEnabled)

        menu.addItem(.separator())
        add("Settings…", #selector(openSettings), icon: "gearshape", key: ",")
        add("Quit RestStop", #selector(quit), icon: "power", key: "q")
    }

    private var statusSymbol: String {
        switch engine.phase {
        case .working: return "timer"
        case .onBreak: return "cup.and.saucer"
        case .manualPause: return "pause.circle"
        case .smartPause: return "video.circle"
        case .away: return "moon"
        case .offHours: return "clock"
        }
    }

    @objc func joinNext() { if let plan = menuJoinPlan { JoinLauncher.open(plan) } }
    @objc func allowCalendar() { CalendarService.shared.requestOrOpenSettings() }
    @objc func toggleAlerts() {
        store.s.alertsEnabled.toggle()
        if store.s.alertsEnabled && !CalendarService.shared.eventsAuthorized { CalendarService.shared.requestEvents() }
    }
    @objc func toggleBlink() { store.s.blinkEnabled.toggle() }
    @objc func togglePosture() { store.s.postureEnabled.toggle() }

    @objc func breakNow() { engine.startBreak(long: false, remote: false) }
    @objc func longBreakNow() { engine.startBreak(long: true, remote: false) }
    @objc func skipBreak() { engine.skip(remote: false) }
    @objc func resumeBreaks() { engine.resume(remote: false) }
    @objc func pauseBreaks(_ sender: NSMenuItem) {
        engine.pause(seconds: sender.tag == 0 ? nil : Double(sender.tag) * 60, remote: false)
    }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func openSettings() { showSettings(tab: nil) }

    /// Shows Settings, on a particular tab if one is named (see SettingsNav.tabs).
    func showSettings(tab: String?) {
        if let tab, SettingsNav.tabs.contains(tab) { nav.tab = tab }
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(store: store, engine: engine, sync: sync, nav: nav, alerts: alerts,
                                                                  showTour: { [unowned self] in openTour() }))
            let w = NSWindow(contentViewController: host)
            w.title = "RestStop Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        if let w = settingsWindow, !w.isVisible, let f = activeScreen()?.visibleFrame {
            w.setContentSize(NSSize(width: 720, height: 600))
            w.setFrameOrigin(NSPoint(x: f.midX - w.frame.width / 2, y: f.midY - w.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }

    /// Shows the tour from its first page (or a given one), in front of everything else.
    func openTour(page: Int = 0) {
        tourWindow?.close()
        let view = TourView(store: store, engine: engine, alerts: alerts,
                            openSettings: { [unowned self] tab in showSettings(tab: tab) },
                            close: { [unowned self] in tourWindow?.close() },
                            page: min(max(page, 0), TourView.pageCount - 1))
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = "Welcome to RestStop"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.setContentSize(TourView.size)   // the window has no size until it is told one, and centring needs it
        if let f = activeScreen()?.visibleFrame {
            w.setFrameOrigin(NSPoint(x: f.midX - w.frame.width / 2, y: f.midY - w.frame.height / 2))
        } else {
            w.center()
        }
        tourWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
    }
}

/// Developer check for pairing: run two copies with different profiles and the same code.
/// "host" shows the code; the other joins with it, then they swap a setting and an event.
enum SyncSelfTest {
    static func run(profile: String, code: String) {
        setvbuf(stdout, nil, _IONBF, 0)
        let sync = SyncService(profile: profile, testPort: profile == "host" ? 47811 : 47812)
        for p in sync.peers { sync.unpair(p) }
        sync.settingsProvider = { (Data("{\"from\":\"\(profile)\"}".utf8), 42) }
        sync.onSettings = { data, at in print("[\(profile)] got settings \(String(decoding: data, as: UTF8.self)) at \(at)") }
        sync.onEvent = { name, value in print("[\(profile)] got event \(name) \(value)") }
        sync.enabled = true
        let other = profile == "host" ? "join" : "host"
        if let id = UserDefaults(suiteName: "local.reststop.\(other)")?.string(forKey: "deviceID") {
            sync.injectLocalPeer(id: id, port: profile == "host" ? 47812 : 47811)
        }
        if profile == "host" {
            sync.forceCode(code)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { sync.pushSettings() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { sync.pair(code: "000000") }   // wrong code first
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { sync.pair(code: code) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { sync.sendEvent("break", 1) }
        }
        var last = ""
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            let now = "status=\(sync.status) peers=\(sync.peers.map(\.name)) online=\(sync.online.count) nearby=\(sync.nearby)"
            if now != last { last = now; print("[\(profile)] \(now)") }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(13))
    }
}

extension NSFont {
    func withWeight(_ w: NSFont.Weight) -> NSFont {
        let d = fontDescriptor.addingAttributes([.traits: [NSFontDescriptor.TraitKey.weight: w]])
        return NSFont(descriptor: d, size: pointSize) ?? self
    }
}
