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
    var statusItem: NSStatusItem!
    var settingsWindow: NSWindow?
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

        let args = CommandLine.arguments
        if args.contains("--demo-break") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.engine.startBreak(long: false, remote: true) }
        } else if args.contains("--demo-alert") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.alerts.showTest() }
        } else if args.contains("--demo-settings") || !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            openSettings()
        }
    }

    /// Opening RestStop again while it's running shows Settings. Handy if the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func registerHotkeys() {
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, key: String = "", tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.tag = tag
            menu.addItem(item)
            return item
        }
        _ = add(engine.statusLine, nil)
        if store.s.alertsEnabled, store.s.showNextEventInMenu,
           let e = CalendarService.shared.nextEvent(excluding: store.s.alertExcludedCalendars) {
            let day = Calendar.current.isDateInToday(e.startDate) ? "" : "tomorrow "
            _ = add("Next: \(e.title ?? "Event") at \(day)\(e.startDate.formatted(date: .omitted, time: .shortened))", nil)
        }
        menu.addItem(.separator())
        if engine.phase == .onBreak {
            _ = add("End Break", #selector(skipBreak))
        } else {
            _ = add("Take a Break Now", #selector(breakNow))
            _ = add("Take a Long Break", #selector(longBreakNow))
            _ = add("Skip the Next Break", #selector(skipBreak))
        }
        menu.addItem(.separator())
        if engine.phase == .manualPause {
            _ = add("Resume Breaks", #selector(resumeBreaks))
        } else {
            let sub = NSMenu()
            for (title, minutes) in [("For 30 minutes", 30), ("For 1 hour", 60), ("For 2 hours", 120), ("Until I resume", 0)] {
                let item = NSMenuItem(title: title, action: #selector(pauseBreaks(_:)), keyEquivalent: "")
                item.target = self
                item.tag = minutes
                sub.addItem(item)
            }
            add("Pause Breaks", nil).submenu = sub
        }
        menu.addItem(.separator())
        _ = add("Settings…", #selector(openSettings), key: ",")
        _ = add("Quit RestStop", #selector(quit), key: "q")
    }

    @objc func breakNow() { engine.startBreak(long: false, remote: false) }
    @objc func longBreakNow() { engine.startBreak(long: true, remote: false) }
    @objc func skipBreak() { engine.skip(remote: false) }
    @objc func resumeBreaks() { engine.resume(remote: false) }
    @objc func pauseBreaks(_ sender: NSMenuItem) {
        engine.pause(seconds: sender.tag == 0 ? nil : Double(sender.tag) * 60, remote: false)
    }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func openSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(store: store, engine: engine, sync: sync, alerts: alerts))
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
