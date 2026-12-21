import SwiftUI

/// The neon drum kit drawing, shared by the Mac panel's Drum Set section and the iPhone app.
/// Drawn in a 300×196 space; pieces play on touch-down and flare for each hit.
struct DrumKitArt: View {
    /// Hit count per piece; each change plays that piece's flare.
    let hits: [DrumSynth.Piece: Int]
    var standColor: Color = .white
    let onHit: (DrumSynth.Piece) -> Void

    static let size = CGSize(width: 300, height: 196)

    var body: some View {
        ZStack {
            // Stands first, so the drums and cymbals sit in front of them.
            // Each stand stops at the edge of a drum in front of it, so none shows through one.
            NeonPath(color: standColor, width: 1.6) { Stands.hiHat(in: $0) }
            NeonPath(color: standColor, width: 1.6) { Stands.crash(in: $0) }
            NeonPath(color: standColor, width: 1.6) { Stands.ride(in: $0) }
            NeonPath(color: standColor, width: 1.6) { Stands.splash(in: $0) }
            NeonPath(color: standColor, width: 1.6) { Stands.snareAndFloor(in: $0) }

            // The ride is at the back, behind the toms; it's the kit's largest cymbal.
            // The bell (its middle) and the open hi-hat light up their cymbals too.
            pad(.ride, CGRect(x: 128, y: 4, width: 88, height: 30), hits: count(.ride) + count(.rideBell)) { CymbalShape(rect: $0, tilt: 6) }
            // The splash: small, over the high tom, left of the ride.
            pad(.splash, CGRect(x: 80, y: 10, width: 44, height: 20)) { CymbalShape(rect: $0, tilt: -7) }
            pad(.hiHat, CGRect(x: 14, y: 44, width: 62, height: 24),
                hits: count(.hiHat) + count(.openHiHat) + count(.hiHatFoot)) { HiHatShape(rect: $0) }
            pad(.crash, CGRect(x: 214, y: 14, width: 80, height: 30)) { CymbalShape(rect: $0, tilt: -9) }
            pad(.highTom, CGRect(x: 94, y: 36, width: 50, height: 44)) { DrumShape(rect: $0, seams: true) }
            pad(.midTom, CGRect(x: 158, y: 36, width: 52, height: 46)) { DrumShape(rect: $0, seams: true) }
            pad(.snare, CGRect(x: 46, y: 90, width: 62, height: 34)) { DrumShape(rect: $0) }
            pad(.floorTom, CGRect(x: 204, y: 84, width: 62, height: 62)) { DrumShape(rect: $0, seams: true) }
            pad(.kick, CGRect(x: 102, y: 70, width: 98, height: 98)) { KickShape(rect: $0) }

            // Spots for the extra sounds, on top so they take the touch:
            // the ride's bell, the hi-hat's top cymbal (open), a stick lying across the snare's
            // rim (cross stick) and the hi-hat's foot pedal.
            pad(.rideBell, CGRect(x: 160, y: 2, width: 24, height: 16)) { _ in EmptyShape() }
            pad(.openHiHat, CGRect(x: 14, y: 40, width: 62, height: 16)) { _ in EmptyShape() }
            pad(.crossStick, CGRect(x: 36, y: 86, width: 32, height: 18)) { StickShape(rect: $0) }
            pad(.hiHatFoot, CGRect(x: 33, y: 163, width: 24, height: 15)) { PedalShape(rect: $0) }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func count(_ piece: DrumSynth.Piece) -> Int { hits[piece, default: 0] }

    private func pad<S: Shape>(_ piece: DrumSynth.Piece, _ rect: CGRect, hits: Int? = nil,
                               shape: @escaping (CGRect) -> S) -> some View {
        Pad(piece: piece, rect: rect, hits: hits ?? count(piece), onHit: { onHit(piece) },
            shape: { shape($0).path(in: $0) })
    }
}


enum Neon {
    static let pink = Color(red: 1, green: 0.27, blue: 0.62)
    static let cyan = Color(red: 0.2, green: 0.85, blue: 1)
    static let purple = Color(red: 0.68, green: 0.42, blue: 1)
    static let yellow = Color(red: 1, green: 0.88, blue: 0.3)
    static let orange = Color(red: 1, green: 0.58, blue: 0.2)

    static func color(_ piece: DrumSynth.Piece) -> Color {
        switch piece {
        case .kick:                         return pink
        case .snare, .crossStick:           return cyan
        case .highTom, .midTom, .floorTom:  return purple
        case .hiHat, .openHiHat, .hiHatFoot, .crash, .splash: return yellow
        case .ride, .rideBell:              return orange
        }
    }
}

/// A stroked path with a bright core and a soft glow. `flare` (0…1) brightens it for a hit.
struct NeonPath: View {
    let color: Color
    var width: CGFloat = 2.4
    var flare: Double = 0
    let path: (CGRect) -> Path

    var body: some View {
        GeometryReader { geo in
            let p = path(CGRect(origin: .zero, size: geo.size))
            ZStack {
                p.stroke(color.opacity(0.55 + 0.45 * flare), style: StrokeStyle(lineWidth: width + 3 + 3 * flare, lineCap: .round, lineJoin: .round))
                    .blur(radius: 4 + 4 * flare)
                p.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                p.stroke(Color.white.opacity(0.35 + 0.5 * flare), style: StrokeStyle(lineWidth: width * 0.35, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

// MARK: - Pad (click handling + flare)

struct Pad: View {
    let piece: DrumSynth.Piece
    let rect: CGRect
    /// Hit count from the kit; each change plays the flare.
    let hits: Int
    let onHit: () -> Void
    let shape: (CGRect) -> Path
    @State private var isDown = false

    var body: some View {
        Color.clear
            .keyframeAnimator(initialValue: HitPose(), trigger: hits) { _, pose in
                NeonPath(color: Neon.color(piece), flare: pose.flare) { shape($0) }
                    .scaleEffect(pose.scale)
            } keyframes: { _ in
                KeyframeTrack(\.flare) {
                    LinearKeyframe(1, duration: 0.03)
                    CubicKeyframe(0, duration: piece.isCymbal ? 0.6 : 0.3)
                }
                KeyframeTrack(\.scale) {
                    CubicKeyframe(piece.isCymbal ? 1.04 : 0.94, duration: 0.04)
                    SpringKeyframe(1, duration: 0.3)
                }
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            // Trigger on mouse-down so the kit responds instantly.
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isDown else { return }
                    isDown = true
                    onHit()
                }
                .onEnded { _ in isDown = false })
            .position(x: rect.midX, y: rect.midY)
            .help(piece.name)
            .accessibilityElement()
            .accessibilityLabel(piece.name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onHit() }
    }
}

struct HitPose {
    var flare: Double = 0
    var scale: CGFloat = 1
}

// MARK: - Shapes (drawn in each pad's own rect)

/// Drum seen from the front and a little above: top head ellipse, shell sides, rounded bottom.
struct DrumShape: Shape {
    let rect: CGRect
    var seams = false

    func path(in r: CGRect) -> Path {
        var p = Path()
        let e = r.height * 0.28
        p.addEllipse(in: CGRect(x: r.minX, y: r.minY, width: r.width, height: e))
        p.move(to: CGPoint(x: r.minX, y: r.minY + e / 2))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - e / 2))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - e / 2), control: CGPoint(x: r.midX, y: r.maxY + e / 2))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + e / 2))
        if seams {
            p.move(to: CGPoint(x: r.midX, y: r.minY + e))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        }
        return p
    }
}

/// Bass drum head-on: outer hoop and an inner ring.
struct KickShape: Shape {
    let rect: CGRect

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addEllipse(in: r.insetBy(dx: 2, dy: 2))
        p.addEllipse(in: r.insetBy(dx: r.width * 0.13, dy: r.height * 0.13))
        return p
    }
}

/// A single tilted cymbal with a small bell.
struct CymbalShape: Shape {
    let rect: CGRect
    let tilt: Double

    func path(in r: CGRect) -> Path {
        var p = Path()
        let h = r.width * 0.16
        p.addEllipse(in: CGRect(x: r.minX + 2, y: r.midY - h / 2, width: r.width - 4, height: h))
        p.addEllipse(in: CGRect(x: r.midX - r.width * 0.1, y: r.midY - h / 2 - 4, width: r.width * 0.2, height: 6))
        return p.applying(CGAffineTransform(translationX: r.midX, y: r.midY)
            .rotated(by: tilt * .pi / 180)
            .translatedBy(x: -r.midX, y: -r.midY))
    }
}

/// Two cymbals clamped shut, with the top one's bell.
struct HiHatShape: Shape {
    let rect: CGRect

    func path(in r: CGRect) -> Path {
        var p = Path()
        let h: CGFloat = 8
        p.addEllipse(in: CGRect(x: r.minX + 2, y: r.midY - h / 2 - 1.5, width: r.width - 4, height: h))
        p.addEllipse(in: CGRect(x: r.minX + 2, y: r.midY - h / 2 + 1.5, width: r.width - 4, height: h))
        p.addEllipse(in: CGRect(x: r.midX - r.width * 0.1, y: r.midY - h / 2 - 4.5, width: r.width * 0.2, height: 5))
        return p
    }
}

/// Nothing drawn: a touch spot on part of another piece, which flares that piece instead.
struct EmptyShape: Shape {
    func path(in r: CGRect) -> Path { Path() }
}

/// A drumstick lying across the snare's rim, for the cross stick.
struct StickShape: Shape {
    let rect: CGRect

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + 4, y: r.maxY - 3))
        p.addLine(to: CGPoint(x: r.maxX - 3, y: r.minY + 5))
        return p
    }
}

/// The hi-hat's foot pedal, a plate between the stand's legs.
struct PedalShape: Shape {
    let rect: CGRect

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + 5, y: r.maxY - 2))
        p.addLine(to: CGPoint(x: r.maxX - 5, y: r.maxY - 2))
        p.addLine(to: CGPoint(x: r.maxX - 8, y: r.minY + 3))
        p.addLine(to: CGPoint(x: r.minX + 8, y: r.minY + 3))
        p.closeSubpath()
        return p
    }
}

// MARK: - Stands (in the kit's 300×182 space)

enum Stands {
    static func tripod(_ p: inout Path, x: CGFloat, top: CGFloat, floor: CGFloat, spread: CGFloat) {
        p.move(to: CGPoint(x: x, y: top))
        p.addLine(to: CGPoint(x: x, y: floor - 16))
        p.move(to: CGPoint(x: x - spread, y: floor))
        p.addLine(to: CGPoint(x: x, y: floor - 16))
        p.addLine(to: CGPoint(x: x + spread, y: floor))
    }

    static func hiHat(in r: CGRect) -> Path {
        var p = Path()
        tripod(&p, x: 45, top: 62, floor: 176, spread: 16)   // from under the bottom cymbal
        return p
    }

    static func ride(in r: CGRect) -> Path {
        var p = Path()
        // No legs: just a post from under the ride, down to where it meets the mid tom's rim.
        p.move(to: CGPoint(x: 196, y: 26))
        p.addLine(to: CGPoint(x: 196, y: 40))
        return p
    }

    static func splash(in r: CGRect) -> Path {
        var p = Path()
        // A short post from under the splash to the high tom's rim, like the ride's.
        p.move(to: CGPoint(x: 104, y: 22))
        p.addLine(to: CGPoint(x: 104, y: 38))
        return p
    }

    static func crash(in r: CGRect) -> Path {
        var p = Path()
        // From under the crash to the floor tom's rim, then on again below the floor tom.
        p.move(to: CGPoint(x: 262, y: 35))
        p.addLine(to: CGPoint(x: 262, y: 87))
        tripod(&p, x: 262, top: 146, floor: 176, spread: 18)
        return p
    }

    /// Snare basket stand and the floor tom's legs.
    static func snareAndFloor(in r: CGRect) -> Path {
        var p = Path()
        tripod(&p, x: 77, top: 124, floor: 176, spread: 14)
        for x in [210.0, 260.0] {
            p.move(to: CGPoint(x: x, y: 145))   // from the floor tom's bottom edge
            p.addLine(to: CGPoint(x: x + (x < 235 ? -6 : 6), y: 176))
        }
        // Kick spurs.
        p.move(to: CGPoint(x: 112, y: 150)); p.addLine(to: CGPoint(x: 104, y: 176))
        p.move(to: CGPoint(x: 190, y: 150)); p.addLine(to: CGPoint(x: 198, y: 176))
        return p
    }
}
