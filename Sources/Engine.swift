import AppKit

/// The break timer. Counts down work time, starts and ends breaks, and holds off when it should.
final class BreakEngine: ObservableObject {
    enum Phase: Equatable {
        case working, onBreak, manualPause, smartPause(String), away, offHours
    }

    @Published private(set) var phase: Phase = .working
    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var breakRemaining: TimeInterval = 0
    @Published private(set) var breakTotal: TimeInterval = 1
    @Published private(set) var breakElapsed: TimeInterval = 0
    @Published private(set) var breakIsLong = false
    @Published private(set) var pauseUntil: Date?

    let store: SettingsStore
    private var s: Settings { store.s }
    private var breaksTaken = 0
    private var lastTick = Date()
    private var deferred: TimeInterval = 0
    private var warningVisible = false
    private var blinkLeft: TimeInterval = 0
    private var postureLeft: TimeInterval = 0
    private var postureCount = Int.random(in: 0..<100)   // start somewhere different each launch
    private var timer: Timer?
    var locked = false

    // Hooks the app fills in.
    var showBreak: (() -> Void)?
    var hideBreak: (() -> Void)?
    var showWarning: (() -> Void)?
    var hideWarning: (() -> Void)?
    var showReminder: ((_ symbol: String, _ text: String) -> Void)?
    var broadcast: ((_ event: String, _ value: Double) -> Void)?
    var alertShowing: (() -> Bool)?

    init(store: SettingsStore) {
        self.store = store
        remaining = store.s.workMinutes * 60
        blinkLeft = store.s.blinkMinutes * 60
        postureLeft = store.s.postureMinutes * 60
    }

    func start() {
        lastTick = Date()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    var nextIsLong: Bool { s.longBreaksEnabled && (breaksTaken + 1) % max(2, s.longBreakEvery) == 0 }

    func settingsChanged() {
        remaining = min(remaining, s.workMinutes * 60)
        blinkLeft = min(blinkLeft, s.blinkMinutes * 60)
        postureLeft = min(postureLeft, s.postureMinutes * 60)
    }

    private func withinHours() -> Bool {
        guard s.hoursEnabled else { return true }
        let c = Calendar.current.dateComponents([.weekday, .hour, .minute], from: Date())
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        guard s.hoursDays.contains(c.weekday ?? 0) else { return false }
        return s.hoursStart <= s.hoursEnd ? (m >= s.hoursStart && m < s.hoursEnd) : (m >= s.hoursStart || m < s.hoursEnd)
    }

    private func dismissWarning() {
        if warningVisible { warningVisible = false; hideWarning?() }
    }

    private func resetWork() {
        remaining = s.workMinutes * 60
        deferred = 0
        dismissWarning()
    }

    /// Time away from the screen counts as a break, so the work timer starts over.
    private func rest(_ p: Phase) {
        if phase != p { resetWork(); phase = p }
    }

    private func tick() {
        let now = Date()
        var dt = now.timeIntervalSince(lastTick)
        lastTick = now
        if dt > 30 {   // the Mac was asleep
            if phase == .onBreak { finishBreak() }
            resetWork()
            dt = 0
        }

        if phase == .onBreak {
            breakRemaining -= dt
            breakElapsed += dt
            if breakRemaining <= 0 { endBreak(completed: true, remote: true) }
            return
        }
        if phase == .manualPause {
            if let until = pauseUntil, now >= until { resume(remote: true) } else { return }
        }
        if locked { rest(.away); return }
        if !withinHours() { rest(.offHours); return }
        if let why = SmartPause.reason(s) {
            dismissWarning()
            phase = .smartPause(why)
            return
        }
        if case .smartPause = phase { remaining = max(remaining, s.cooldownSeconds) }

        let idle = Sensors.idleSeconds()
        if idle >= s.idleResetMinutes * 60 { rest(.away); return }
        phase = .working
        if idle > 120 { return }   // probably not at the screen: stop counting

        remaining -= dt
        tickReminders(dt)

        if s.warningSeconds > 0, remaining <= s.warningSeconds, remaining > 0, !warningVisible {
            warningVisible = true
            showWarning?()
        }
        if remaining <= 0 {
            remaining = 0
            let typing = s.deferWhileTyping && Sensors.busyInput() && deferred < 30
            if typing || alertShowing?() == true { deferred += dt; return }
            startBreak(long: nextIsLong, remote: false)
        }
    }

    private func tickReminders(_ dt: TimeInterval) {
        if s.blinkEnabled {
            blinkLeft -= dt
            if blinkLeft <= 0 { blinkLeft = s.blinkMinutes * 60; showReminder?("eye", s.blinkText) }
        }
        if s.postureEnabled {
            postureLeft -= dt
            if postureLeft <= 0 { postureLeft = s.postureMinutes * 60; showReminder?("figure.stand", nextPostureTip()) }
        }
    }

    func nextPostureTip() -> String {
        postureCount += 1
        return s.postureMessage(postureCount)
    }

    // MARK: Actions (remote = came from a paired Mac, so don't send it back)

    func startBreak(long: Bool, remote: Bool) {
        if phase == .onBreak { return }
        dismissWarning()
        pauseUntil = nil
        breakIsLong = long
        breakTotal = long ? s.longBreakMinutes * 60 : s.breakSeconds
        breakRemaining = breakTotal
        breakElapsed = 0
        phase = .onBreak
        showBreak?()
        if s.playSounds { NSSound(named: "Glass")?.play() }
        if !remote { broadcast?("break", long ? 1 : 0) }
    }

    private func finishBreak() {
        hideBreak?()
        phase = .working
    }

    func endBreak(completed: Bool, remote: Bool) {
        guard phase == .onBreak else { return }
        finishBreak()
        if completed { breaksTaken += 1 }
        if s.playSounds { NSSound(named: completed ? "Hero" : "Pop")?.play() }
        resetWork()
        lastTick = Date()
        if !remote { broadcast?("endBreak", 0) }
    }

    func skip(remote: Bool) {
        if phase == .onBreak {
            guard s.allowSkip || remote else { return }
            endBreak(completed: false, remote: true)
        } else {
            resetWork()
        }
        if !remote { broadcast?("skip", 0) }
    }

    func snooze(remote: Bool) {
        if phase == .onBreak {
            guard s.allowSkip || remote else { return }
            finishBreak()
        }
        resetWork()
        remaining = s.snoozeMinutes * 60
        if !remote { broadcast?("snooze", 0) }
    }

    func pause(seconds: Double?, remote: Bool) {
        if phase == .onBreak { finishBreak() }
        dismissWarning()
        pauseUntil = seconds.map { Date().addingTimeInterval($0) }
        phase = .manualPause
        if !remote { broadcast?("pause", seconds ?? -1) }
    }

    func resume(remote: Bool) {
        guard phase == .manualPause else { return }
        pauseUntil = nil
        phase = .working
        lastTick = Date()
        if !remote { broadcast?("resume", 0) }
    }

    func togglePause() {
        if phase == .manualPause { resume(remote: false) } else { pause(seconds: nil, remote: false) }
    }

    /// An action that happened on a paired Mac.
    func applyRemote(_ event: String, _ value: Double) {
        switch event {
        case "break":
            // Only follow along if someone is actually using this Mac and it isn't in a meeting.
            if phase == .working, Sensors.idleSeconds() < 120 { startBreak(long: value == 1, remote: true) }
        case "endBreak": endBreak(completed: false, remote: true)
        case "skip": skip(remote: true)
        case "snooze": snooze(remote: true)
        case "pause": pause(seconds: value < 0 ? nil : value, remote: true)
        case "resume": resume(remote: true)
        default: break
        }
    }

    var statusLine: String {
        switch phase {
        case .working: return "Next \(nextIsLong ? "long " : "")break in \(clock(remaining))"
        case .onBreak: return "On a break — \(clock(breakRemaining)) left"
        case .manualPause:
            if let u = pauseUntil {
                return "Paused until \(u.formatted(date: .omitted, time: .shortened))"
            }
            return "Paused until you resume"
        case .smartPause(let why): return "Holding breaks: \(why)"
        case .away: return "You're away — timer will restart"
        case .offHours: return "Outside working hours"
        }
    }
}
