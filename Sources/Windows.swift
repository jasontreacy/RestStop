import AppKit
import SwiftUI

final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Lets buttons in a floating panel respond to the first click without activating the app.
final class ClickHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Covers every screen with a SwiftUI view (used for breaks and meeting alerts).
final class OverlayController {
    private var windows: [NSWindow] = []
    private let level: NSWindow.Level

    // A break and a meeting alert can be up at the same time, so the app to go back to is shared:
    // remembered when the first overlay appears, brought back when the last one closes.
    private static var visibleCount = 0
    private static var previousApp: NSRunningApplication?

    init(level: NSWindow.Level) { self.level = level }

    var isVisible: Bool { !windows.isEmpty }

    func show<V: View>(_ make: () -> V) {
        let wasVisible = isVisible
        close()
        if !wasVisible {
            if Self.visibleCount == 0 {
                let front = NSWorkspace.shared.frontmostApplication
                Self.previousApp = front?.processIdentifier == getpid() ? nil : front
            }
            Self.visibleCount += 1
        }
        for screen in NSScreen.screens {
            let w = KeyWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.setFrame(screen.frame, display: false)
            w.level = level
            w.isOpaque = false
            w.backgroundColor = .clear
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: make())
            w.alphaValue = 0
            w.orderFrontRegardless()
            w.animator().alphaValue = 1
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKey()
    }

    /// Fades the overlay out. `restoreFocus` brings back the app that was in front before it appeared.
    func hide(restoreFocus: Bool = true) {
        let closing = windows
        windows = []
        guard !closing.isEmpty else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            closing.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            closing.forEach { $0.orderOut(nil) }
        })
        Self.visibleCount = max(0, Self.visibleCount - 1)
        guard Self.visibleCount == 0 else { return }   // another overlay is still up: leave focus with it
        if restoreFocus { Self.previousApp?.activate() }
        Self.previousApp = nil
    }

    private func close() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

enum Theme {
    static let names = ["dusk", "forest", "ocean", "sunrise", "slate"]
    static func colors(_ name: String) -> [Color] {
        switch name {
        case "forest": return [Color(red: 0.04, green: 0.20, blue: 0.16), Color(red: 0.08, green: 0.38, blue: 0.33)]
        case "ocean": return [Color(red: 0.03, green: 0.12, blue: 0.28), Color(red: 0.06, green: 0.36, blue: 0.52)]
        case "sunrise": return [Color(red: 0.45, green: 0.16, blue: 0.24), Color(red: 0.85, green: 0.45, blue: 0.25)]
        case "slate": return [Color(red: 0.07, green: 0.08, blue: 0.10), Color(red: 0.18, green: 0.20, blue: 0.24)]
        default: return [Color(red: 0.10, green: 0.08, blue: 0.28), Color(red: 0.36, green: 0.20, blue: 0.50)]
        }
    }
}

/// What sits behind a break or alert: frosted glass showing the desktop, or a solid colour.
struct OverlayBackdrop: View {
    let colors: [Color]
    let glass: Bool

    var body: some View {
        let tint = LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        if glass {
            ZStack {
                BehindWindowBlur()
                tint.opacity(0.30)
            }
        } else {
            tint
        }
    }
}

/// Blurs whatever is on screen behind the window (the system's frosted-glass material).
struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .vibrantDark)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension View {
    /// Apple's Liquid Glass on macOS 26 and later; a frosted material on older systems.
    @ViewBuilder func glass<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    /// The floating card that holds a break's or alert's content when the glass look is on.
    @ViewBuilder func overlayCard(glass: Bool) -> some View {
        if glass {
            self.glass(in: RoundedRectangle(cornerRadius: 52, style: .continuous))
        } else {
            self
        }
    }

    @ViewBuilder func overlayButton(glass: Bool, prominent: Bool = false) -> some View {
        if glass, #available(macOS 26.0, *) {
            if prominent {
                self.font(.system(size: 16, weight: .semibold)).buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule).controlSize(.extraLarge)
            } else {
                self.font(.system(size: 16, weight: .medium)).foregroundStyle(.white).buttonStyle(.glass)
                    .buttonBorderShape(.capsule).controlSize(.extraLarge)
            }
        } else {
            self.buttonStyle(PillButton(prominent: prominent))
        }
    }
}

struct PillButton: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Capsule().fill(.white.opacity(prominent ? 0.95 : (configuration.isPressed ? 0.3 : 0.16))))
            .foregroundStyle(prominent ? Color.black : Color.white)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// The full-screen break.
struct BreakView: View {
    @ObservedObject var engine: BreakEngine
    @ObservedObject var store: SettingsStore

    var body: some View {
        let s = store.s
        ZStack {
            OverlayBackdrop(colors: Theme.colors(s.theme), glass: s.overlayGlass)
            VStack(spacing: 28) {
                AnimatedDoodle(kind: engine.breakIsLong ? .mug : .eyes, size: 180)
                Text(engine.breakIsLong ? s.longBreakMessage : s.breakMessage)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                ZStack {
                    Circle().stroke(.white.opacity(0.18), lineWidth: 8)
                    Circle().trim(from: 0, to: max(0, min(1, engine.breakRemaining / max(1, engine.breakTotal))))
                        .stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.5), value: engine.breakRemaining)
                    Text(clock(engine.breakRemaining))
                        .font(.system(size: 44, weight: .medium, design: .rounded)).monospacedDigit()
                }
                .frame(width: 170, height: 170)
                if s.allowSkip {
                    HStack(spacing: 14) {
                        Button("Snooze \(Int(s.snoozeMinutes)) min") { engine.snooze(remote: false) }
                            .overlayButton(glass: s.overlayGlass)
                        Button("Skip") { engine.skip(remote: false) }
                            .overlayButton(glass: s.overlayGlass)
                            .keyboardShortcut(.cancelAction)
                    }
                    .opacity(engine.breakElapsed >= s.skipDelaySeconds ? 1 : 0)
                    .disabled(engine.breakElapsed < s.skipDelaySeconds)
                    Text("Press Esc to skip").font(.footnote).opacity(engine.breakElapsed >= s.skipDelaySeconds ? 0.5 : 0)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 70).padding(.vertical, 54)
            .overlayCard(glass: s.overlayGlass)
            .padding(40)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .environment(\.controlActiveState, .key)   // keep buttons bright on every display
    }
}

/// Small heads-up shown a few seconds before a break.
struct WarningView: View {
    @ObservedObject var engine: BreakEngine
    @ObservedObject var store: SettingsStore

    private var headline: String {
        if engine.remaining <= 0 { return "Break when you stop typing" }
        if engine.remaining > 90 { return "Break in \(clock(engine.remaining))" }
        return "Break in \(Int(engine.remaining.rounded(.up)))s"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AnimatedDoodle(kind: .eyes, size: 34)
                Text(verbatim: headline).font(.headline).monospacedDigit()
            }
            HStack(spacing: 6) {
                Button("Start now") { engine.startBreak(long: engine.nextIsLong, remote: false) }
                Button("Snooze \(Int(store.s.snoozeMinutes))m") { engine.snooze(remote: false) }
                Button("Skip") { engine.skip(remote: false) }
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 256, alignment: .leading)
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(10)
    }
}

final class WarningPanel {
    private var panel: NSPanel?

    func show(engine: BreakEngine, store: SettingsStore) {
        hide()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 250, height: 84),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.hidesOnDeactivate = false   // panels normally vanish when their app isn't in front
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        let host = ClickHostingView(rootView: WarningView(engine: engine, store: store))
        let size = host.fittingSize
        p.contentView = host
        p.setContentSize(size)
        if let f = activeScreen()?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: f.maxX - size.width - 6, y: f.maxY - size.height - 6))
        }
        p.orderFrontRegardless()
        panel = p
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// A brief, click-through nudge (blink, posture) near the top of the screen.
final class ReminderToast {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(symbol: String, text: String, seconds: Double, sound: Bool) {
        hideWork?.cancel()
        panel?.orderOut(nil)
        let view = HStack(spacing: 12) {
            AnimatedDoodle(kind: symbol == "eye" ? .eyes : .giraffe, size: 52)
            Text(text).font(.system(size: 20, weight: .semibold, design: .rounded))
        }
        .padding(.leading, 12).padding(.trailing, 26).padding(.vertical, 10)
        .glass(in: Capsule())
        .fixedSize()
        .padding(20)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.hidesOnDeactivate = false   // panels normally vanish when their app isn't in front
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.contentView = host
        if let f = activeScreen()?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.maxY - size.height - 30))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        p.animator().alphaValue = 1
        panel = p
        if sound { NSSound(named: "Tink")?.play() }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let p = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; p.animator().alphaValue = 0 },
                                                 completionHandler: { p.orderOut(nil) })
            self.panel = nil
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, seconds), execute: work)
    }
}
