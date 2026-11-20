import AppKit
import SwiftUI

/// RestStop's cartoon characters. Everything is drawn in code on a 100 x 100 grid, so there are
/// no image files to ship and the drawings stay sharp at any size.
enum DoodleKind {
    case eyes        // short break, blink reminder, app icon
    case mug         // long break
    case calendar    // meeting alert
    case checklist   // reminder alert
    case giraffe     // posture reminder
}

private let ink = Color(red: 0.13, green: 0.11, blue: 0.25)
private let pink = Color(red: 1.0, green: 0.55, blue: 0.62)
private let cream = Color(red: 1.0, green: 0.96, blue: 0.88)
private let gold = Color(red: 1.0, green: 0.78, blue: 0.34)
private let brown = Color(red: 0.71, green: 0.40, blue: 0.11)

private func pen(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
private func oval(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
}
private func arc(_ from: CGPoint, _ to: CGPoint, bend: CGPoint) -> Path {
    var p = Path(); p.move(to: from); p.addQuadCurve(to: to, control: bend); return p
}
private func stroke(_ from: CGPoint, _ to: CGPoint) -> Path {
    var p = Path(); p.move(to: from); p.addLine(to: to); return p
}
private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
}

/// One character at one moment in time. `time` drives the little movements.
struct Doodle: View {
    let kind: DoodleKind
    var time: Double = 0
    var appIcon = false

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            ctx.translateBy(x: (size.width - s) / 2, y: (size.height - s) / 2)
            ctx.scaleBy(x: s / 100, y: s / 100)
            if appIcon {
                let tile = box(10, 10, 80, 80, 18)
                ctx.fill(tile, with: .linearGradient(Gradient(colors: [Color(red: 1.0, green: 0.86, blue: 0.30), Color(red: 1.0, green: 0.62, blue: 0.20)]),
                                                     startPoint: pt(50, 10), endPoint: pt(50, 90)))
                ctx.translateBy(x: 10, y: 10)
                ctx.scaleBy(x: 0.8, y: 0.8)
                Self.face(&ctx, time)
                return
            }
            // A round sticker with a white rim, so the drawing reads on any background.
            ctx.fill(oval(50, 50, 48, 48), with: .color(.white))
            ctx.fill(oval(50, 50, 44, 44), with: .color(Self.background(kind)))
            ctx.clip(to: oval(50, 50, 44, 44))
            switch kind {
            case .eyes: Self.face(&ctx, time)
            case .mug: Self.mug(&ctx, time)
            case .calendar: Self.calendar(&ctx, time)
            case .checklist: Self.checklist(&ctx, time)
            case .giraffe: Self.giraffe(&ctx, time)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private static func background(_ kind: DoodleKind) -> Color {
        switch kind {
        case .eyes: return Color(red: 1.0, green: 0.82, blue: 0.25)
        case .mug: return Color(red: 0.18, green: 0.77, blue: 0.71)
        case .calendar: return Color(red: 0.30, green: 0.59, blue: 1.0)
        case .checklist: return Color(red: 0.61, green: 0.36, blue: 0.90)
        case .giraffe: return Color(red: 0.56, green: 0.79, blue: 0.90)
        }
    }

    /// A big googly eye that wanders and blinks.
    private static func googly(_ ctx: inout GraphicsContext, _ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ t: Double) {
        let eye = oval(cx, cy, rx, ry)
        ctx.fill(eye, with: .color(.white))
        let px = cx + sin(t * 0.9) * rx * 0.38
        let py = cy + sin(t * 0.6 + 1) * ry * 0.3
        let pr = rx * 0.5
        ctx.fill(oval(px, py, pr, pr), with: .color(ink))
        ctx.fill(oval(px - pr * 0.35, py - pr * 0.38, pr * 0.28, pr * 0.28), with: .color(.white))
        let phase = t.truncatingRemainder(dividingBy: 3.6)
        let closed = phase < 0.26 ? sin(phase / 0.26 * .pi) : 0
        if closed > 0.02 {
            var lid = ctx
            lid.clip(to: eye)
            lid.fill(Path(CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2 * closed)),
                     with: .color(Color(red: 0.96, green: 0.68, blue: 0.10)))
        }
        ctx.stroke(eye, with: .color(ink), style: pen(3.5))
    }

    private static func face(_ ctx: inout GraphicsContext, _ t: Double) {
        ctx.fill(oval(21, 69, 6, 5), with: .color(pink.opacity(0.85)))
        ctx.fill(oval(79, 69, 6, 5), with: .color(pink.opacity(0.85)))
        let lift = sin(t * 0.6 + 1) * 1.2
        ctx.stroke(arc(pt(20, 25 + lift), pt(43, 22 + lift), bend: pt(31, 14 + lift)), with: .color(ink), style: pen(3.5))
        ctx.stroke(arc(pt(57, 22 + lift), pt(80, 25 + lift), bend: pt(69, 14 + lift)), with: .color(ink), style: pen(3.5))
        googly(&ctx, 33, 47, 15, 19, t)
        googly(&ctx, 67, 47, 15, 19, t)
        ctx.stroke(arc(pt(39, 76), pt(61, 76), bend: pt(50, 88)), with: .color(ink), style: pen(3.5))
    }

    private static func mug(_ ctx: inout GraphicsContext, _ t: Double) {
        for (i, x) in [39.0, 48.0, 57.0].enumerated() {   // steam
            var p = Path()
            let phase = t * 2.2 + Double(i) * 1.3
            p.move(to: pt(x, 38))
            for k in 1...8 { p.addLine(to: pt(x + sin(phase + Double(k) * 0.8) * 2.4, 38 - Double(k) * 2.7)) }
            ctx.stroke(p, with: .color(.white.opacity(0.85)), style: pen(3))
        }
        ctx.translateBy(x: 0, y: sin(t * 2) * 1.2)
        var handle = Path()
        handle.move(to: pt(66, 52))
        handle.addCurve(to: pt(66, 72), control1: pt(85, 49), control2: pt(85, 75))
        ctx.stroke(handle, with: .color(ink), style: pen(4))
        let body = box(26, 43, 42, 38, 10)
        ctx.fill(body, with: .color(cream))
        ctx.stroke(body, with: .color(ink), style: pen(3.5))
        ctx.stroke(arc(pt(35, 59), pt(42, 59), bend: pt(38.5, 53)), with: .color(ink), style: pen(3))
        ctx.stroke(arc(pt(52, 59), pt(59, 59), bend: pt(55.5, 53)), with: .color(ink), style: pen(3))
        ctx.fill(oval(33, 65, 3.5, 2.5), with: .color(pink))
        ctx.fill(oval(61, 65, 3.5, 2.5), with: .color(pink))
        ctx.stroke(arc(pt(43, 66), pt(51, 66), bend: pt(47, 72)), with: .color(ink), style: pen(3))
    }

    private static func calendar(_ ctx: inout GraphicsContext, _ t: Double) {
        let buzz = 0.35 + 0.65 * abs(sin(t * 6.4))
        for side in [-1.0, 1.0] {   // "ringing" lines either side
            ctx.stroke(stroke(pt(50 + side * 36, 40), pt(50 + side * 31, 43)), with: .color(.white.opacity(buzz)), style: pen(3))
            ctx.stroke(stroke(pt(50 + side * 38, 53), pt(50 + side * 32, 53)), with: .color(.white.opacity(buzz)), style: pen(3))
            ctx.stroke(stroke(pt(50 + side * 36, 66), pt(50 + side * 31, 63)), with: .color(.white.opacity(buzz)), style: pen(3))
        }
        var c = ctx
        c.translateBy(x: 50, y: 56 - abs(sin(t * 3.2)) * 4)
        c.rotate(by: .degrees(sin(t * 6.4) * 4))
        c.translateBy(x: -50, y: -56)
        let page = box(27, 30, 46, 50, 8)
        c.fill(page, with: .color(.white))
        var band = c
        band.clip(to: page)
        band.fill(Path(CGRect(x: 27, y: 30, width: 46, height: 14)), with: .color(Color(red: 0.93, green: 0.26, blue: 0.30)))
        c.stroke(stroke(pt(27, 44), pt(73, 44)), with: .color(ink), style: pen(3))
        c.stroke(page, with: .color(ink), style: pen(3.5))
        c.fill(box(37, 24, 5, 12, 2.5), with: .color(ink))
        c.fill(box(58, 24, 5, 12, 2.5), with: .color(ink))
        for x in [42.0, 58.0] {
            c.fill(oval(x, 56, 3.2, 3.8), with: .color(ink))
            c.fill(oval(x + 1, 54.6, 1.1, 1.1), with: .color(.white))
        }
        c.fill(oval(35.5, 63, 3, 2.2), with: .color(pink))
        c.fill(oval(64.5, 63, 3, 2.2), with: .color(pink))
        var mouth = Path()
        mouth.move(to: pt(43, 64))
        mouth.addLine(to: pt(57, 64))
        mouth.addQuadCurve(to: pt(43, 64), control: pt(50, 78))
        mouth.closeSubpath()
        c.fill(mouth, with: .color(ink))
        var tongue = c
        tongue.clip(to: mouth)
        tongue.fill(oval(50, 72, 4.5, 3), with: .color(pink))
    }

    private static func checklist(_ ctx: inout GraphicsContext, _ t: Double) {
        var c = ctx
        c.translateBy(x: 50, y: 52)
        c.rotate(by: .degrees(-6 + sin(t * 2) * 2))
        c.translateBy(x: -50, y: -52)
        let paper = box(29, 24, 42, 56, 6)
        c.fill(paper, with: .color(.white))
        c.stroke(paper, with: .color(ink), style: pen(3.5))
        for (i, y) in [38.0, 52.0, 66.0].enumerated() {
            c.stroke(box(35, y - 4, 8, 8, 2), with: .color(ink), style: pen(2.2))
            c.stroke(stroke(pt(49, y), pt(64 - Double(i) * 4, y)), with: .color(ink), style: pen(3))
            if i < 2 || t.truncatingRemainder(dividingBy: 2.4) > 1.2 {   // the last box keeps getting ticked
                var tick = Path()
                tick.move(to: pt(35.5, y))
                tick.addLine(to: pt(38.5, y + 3))
                tick.addLine(to: pt(45, y - 5.5))
                c.stroke(tick, with: .color(Color(red: 0.18, green: 0.78, blue: 0.33)), style: pen(3))
            }
        }
    }

    private static func giraffe(_ ctx: inout GraphicsContext, _ t: Double) {
        ctx.translateBy(x: 0, y: sin(t * 1.6) * 1.6)
        var neck = Path()
        neck.move(to: pt(38, 110)); neck.addLine(to: pt(45, 42)); neck.addLine(to: pt(60, 42)); neck.addLine(to: pt(64, 110))
        neck.closeSubpath()
        ctx.fill(neck, with: .color(gold))
        var spots = ctx
        spots.clip(to: neck)
        for (x, y, r) in [(51.0, 60.0, 4.0), (57.0, 73.0, 4.5), (46.0, 80.0, 4.0), (56.0, 90.0, 4.0)] {
            spots.fill(oval(x, y, r, r * 0.8), with: .color(brown))
        }
        ctx.stroke(neck, with: .color(ink), style: pen(3.5))
        for (x1, x2) in [(50.0, 48.0), (58.0, 59.0)] {   // the little horns
            ctx.stroke(stroke(pt(x1, 27), pt(x2, 15)), with: .color(ink), style: pen(3))
            ctx.fill(oval(x2, 14, 3, 3), with: .color(brown))
            ctx.stroke(oval(x2, 14, 3, 3), with: .color(ink), style: pen(2))
        }
        ctx.fill(oval(40, 31, 6, 3.5), with: .color(gold))
        ctx.stroke(oval(40, 31, 6, 3.5), with: .color(ink), style: pen(2.5))
        let head = oval(61, 37.5, 20, 12.5)
        ctx.fill(head, with: .color(gold))
        var snout = ctx
        snout.clip(to: head)
        snout.fill(oval(75, 40, 11, 9), with: .color(cream))
        ctx.stroke(head, with: .color(ink), style: pen(3.5))
        ctx.fill(oval(56, 34, 2.8, 3.2), with: .color(ink))
        ctx.fill(oval(57, 32.8, 1, 1), with: .color(.white))
        ctx.fill(oval(75.5, 36.5, 1.2, 1.2), with: .color(ink))
        ctx.fill(oval(60, 42, 3, 2.2), with: .color(pink))
        ctx.stroke(arc(pt(65, 43), pt(76, 42), bend: pt(71, 47.5)), with: .color(ink), style: pen(2.8))
    }
}

/// A character that moves on its own.
struct AnimatedDoodle: View {
    let kind: DoodleKind
    let size: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Doodle(kind: kind, time: timeline.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.28), radius: size * 0.05, y: size * 0.03)
    }
}

/// Saves the app icon as a PNG (used once by build.sh).
@MainActor
func renderAppIcon(to path: String) -> Bool {
    let renderer = ImageRenderer(content: Doodle(kind: .eyes, time: 4.83, appIcon: true).frame(width: 1024, height: 1024))
    renderer.scale = 1
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}

/// Saves a picture of every character side by side (a developer check of the drawings).
@MainActor
func renderDoodleSheet(to path: String) -> Bool {
    let kinds: [DoodleKind] = [.eyes, .mug, .calendar, .checklist, .giraffe]
    let sheet = VStack(spacing: 30) {
        HStack(spacing: 30) { ForEach(0..<5, id: \.self) { Doodle(kind: kinds[$0], time: 4.83).frame(width: 300, height: 300) } }
        HStack(spacing: 30) { ForEach(0..<5, id: \.self) { Doodle(kind: kinds[$0], time: 7.3).frame(width: 300, height: 300) } }
    }
    .padding(40)
    .background(LinearGradient(colors: Theme.colors("dusk"), startPoint: .topLeading, endPoint: .bottomTrailing))
    let renderer = ImageRenderer(content: sheet)
    renderer.scale = 1
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}

/// The pair of eyes in the menu bar. They change with what RestStop is doing.
enum MenuIcon {
    enum Mood { case open, happy, flat, asleep }

    static func image(_ mood: Mood) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 16), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            for cx in [6.0, 16.0] {
                let path = NSBezierPath()
                path.lineWidth = 1.6
                path.lineCapStyle = .round
                switch mood {
                case .open:
                    path.appendOval(in: NSRect(x: cx - 4.2, y: 2.4, width: 8.4, height: 11.2))
                    NSBezierPath(ovalIn: NSRect(x: cx - 0.8, y: 5.2, width: 3.8, height: 3.8)).fill()
                case .happy:   // ^ ^  enjoying a break
                    path.move(to: NSPoint(x: cx - 4, y: 5.5))
                    path.curve(to: NSPoint(x: cx + 4, y: 5.5), controlPoint1: NSPoint(x: cx - 2, y: 12.5), controlPoint2: NSPoint(x: cx + 2, y: 12.5))
                case .flat:    // – –  breaks on hold
                    path.move(to: NSPoint(x: cx - 4, y: 8))
                    path.line(to: NSPoint(x: cx + 4, y: 8))
                case .asleep:  // ᴗ ᴗ  away
                    path.move(to: NSPoint(x: cx - 4, y: 9.5))
                    path.curve(to: NSPoint(x: cx + 4, y: 9.5), controlPoint1: NSPoint(x: cx - 2, y: 3.5), controlPoint2: NSPoint(x: cx + 2, y: 3.5))
                }
                path.stroke()
            }
            return true
        }
        image.isTemplate = true   // lets macOS colour it for light and dark menu bars
        return image
    }
}

/// The display the mouse is on: where small pop-ups should appear.
func activeScreen() -> NSScreen? {
    let mouse = NSEvent.mouseLocation
    return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
}
