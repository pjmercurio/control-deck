import SwiftUI

/// A small horizontal fader in the panel's current fader look: console (slot + capped knob),
/// studio (line + round knob), meter (LED row), or nil for the plain bar of the Vertical Bars
/// layout. Relative drag, scroll wheel, and a marked centre (`detent`) it snaps to when close.
struct MiniFader: View {
    @Binding var value: Double          // 0…1
    var style: FaderStyle?
    var tint: Color = .accentColor
    /// Position of a centre mark (e.g. 0 dB), snapped to within a small range.
    var detent: Double? = nil
    var height: CGFloat = 16

    @Environment(\.isEnabled) private var isEnabled
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let cap = capSize
            let travel = max(w - cap.width, 1)
            ZStack(alignment: .leading) {
                Canvas { ctx, size in drawTrack(ctx, size, cap: cap, travel: travel) }
                if let style {
                    capView(style)
                        .frame(width: cap.width, height: cap.height)
                        .offset(x: value * travel)
                }
            }
            .frame(width: w, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard isEnabled else { return }
                        if dragStart == nil { dragStart = value }
                        value = snap(clamp((dragStart ?? value) + g.translation.width / travel))
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .background(ScrollWheelCatcher { dy in
                guard isEnabled else { return }
                value = snap(clamp(value + dy / 300))
            })
        }
        .frame(height: height)
        .opacity(isEnabled ? 1 : 0.45)
    }

    private var capSize: CGSize {
        switch style {
        case .console: return CGSize(width: 10, height: height)
        case .studio:  return CGSize(width: 12, height: 12)
        case .meter:   return CGSize(width: 3, height: height)
        case nil:      return CGSize(width: 0, height: height)
        }
    }

    private func clamp(_ v: Double) -> Double { max(0, min(1, v)) }

    private func snap(_ v: Double) -> Double {
        guard let detent, abs(v - detent) < 0.025 else { return v }
        return detent
    }

    // MARK: Track

    private func drawTrack(_ ctx: GraphicsContext, _ size: CGSize, cap: CGSize, travel: CGFloat) {
        let cy = size.height / 2
        let left = cap.width / 2
        let right = left + travel
        let capX = left + value * travel

        switch style {
        case .console:
            for i in 0...10 {
                let x = left + travel * CGFloat(i) / 10
                let long = i % 5 == 0
                var p = Path()
                p.move(to: CGPoint(x: x, y: cy - (long ? 8 : 6.5)))
                p.addLine(to: CGPoint(x: x, y: cy - 3.5))
                p.move(to: CGPoint(x: x, y: cy + 3.5))
                p.addLine(to: CGPoint(x: x, y: cy + (long ? 8 : 6.5)))
                ctx.stroke(p, with: .color(Color.secondary.opacity(long ? 0.8 : 0.4)), lineWidth: 0.75)
            }
            let slot = Path(roundedRect: CGRect(x: left - 1.5, y: cy - 2, width: travel + 3, height: 4), cornerRadius: 2)
            ctx.fill(slot, with: .color(Color.black.opacity(0.55)))
            ctx.stroke(slot, with: .color(Color.white.opacity(0.08)), lineWidth: 0.5)
            var level = Path()
            level.move(to: CGPoint(x: left, y: cy))
            level.addLine(to: CGPoint(x: capX, y: cy))
            ctx.stroke(level, with: .color(tint.opacity(isEnabled ? 0.95 : 0.3)), style: StrokeStyle(lineWidth: 2, lineCap: .round))

        case .studio:
            var rail = Path()
            rail.move(to: CGPoint(x: left, y: cy))
            rail.addLine(to: CGPoint(x: right, y: cy))
            ctx.stroke(rail, with: .color(Color.secondary.opacity(0.25)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            var fill = Path()
            fill.move(to: CGPoint(x: left, y: cy))
            fill.addLine(to: CGPoint(x: capX, y: cy))
            ctx.stroke(fill, with: .color(tint.opacity(isEnabled ? 1 : 0.35)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            if let detent {
                let x = left + detent * travel
                ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: cy + 5, width: 2, height: 2)), with: .color(Color.secondary.opacity(0.7)))
            }

        case .meter:
            let segments = 20
            let gap: CGFloat = 1.5
            let segW = (size.width - CGFloat(segments - 1) * gap) / CGFloat(segments)
            for s in 0..<segments {
                let fraction = (Double(s) + 0.5) / Double(segments)
                let rect = CGRect(x: CGFloat(s) * (segW + gap), y: cy - 4, width: segW, height: 8)
                let color: Color = fraction < 0.6 ? .green : (fraction < 0.85 ? .yellow : .red)
                let fill = fraction <= value ? color.opacity(isEnabled ? 0.9 : 0.35) : Color.secondary.opacity(0.15)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(fill))
            }

        case nil:
            // Vertical Bars look: a rounded bar filled up to the value.
            let bar = CGRect(x: 0, y: cy - 5, width: size.width, height: 10)
            ctx.fill(Path(roundedRect: bar, cornerRadius: 5), with: .color(Color.secondary.opacity(0.18)))
            var clipped = ctx
            clipped.clip(to: Path(roundedRect: bar, cornerRadius: 5))
            clipped.fill(Path(CGRect(x: 0, y: bar.minY, width: size.width * value, height: bar.height)),
                         with: .color(tint.opacity(isEnabled ? 0.9 : 0.35)))
            if let detent {
                let x = size.width * detent
                ctx.fill(Path(CGRect(x: x - 0.5, y: bar.minY + 2, width: 1, height: bar.height - 4)),
                         with: .color(Color.primary.opacity(0.35)))
            }
        }
    }

    // MARK: Cap

    @ViewBuilder
    private func capView(_ style: FaderStyle) -> some View {
        switch style {
        case .console:
            ZStack {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.62)],
                                         startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
                Rectangle().fill(tint).frame(width: 1.5)
                    .padding(.vertical, 2.5)
            }
            .shadow(color: .black.opacity(0.4), radius: 1.2, y: 1)
        case .studio:
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(tint, lineWidth: 2))
                .shadow(color: .black.opacity(0.35), radius: 1.2, y: 0.5)
        case .meter:
            Capsule()
                .fill(Color.primary)
                .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
        }
    }
}
