import SwiftUI

enum FaderStyle: String, CaseIterable, Identifiable {
    case console, studio, meter
    var id: String { rawValue }
    var title: String {
        switch self {
        case .console: return "Console (cap + slot)"
        case .studio:  return "Studio (line + knob)"
        case .meter:   return "Meter (LED ladder)"
        }
    }

    /// Size of the draggable cap; travel = height - cap height.
    var capSize: CGSize {
        switch self {
        case .console: return CGSize(width: 34, height: 18)
        case .studio:  return CGSize(width: 18, height: 18)
        case .meter:   return CGSize(width: 38, height: 6)
        }
    }
}

/// Audio-console style vertical fader. Relative drag (no jump), scroll wheel supported.
struct Fader: View {
    @Binding var value: Double
    var symbol: String
    var style: FaderStyle
    var tint: Color = .accentColor
    var height: CGFloat = 140
    var width: CGFloat = 52
    var onSymbolTap: (() -> Void)? = nil
    /// Optional real-time level (0…1), drawn exactly over the level line.
    var liveLevel: Double? = nil

    @Environment(\.isEnabled) private var isEnabled
    @State private var dragStart: Double?

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let size = geo.size
                let cap = style.capSize
                let travel = max(size.height - cap.height, 1)
                ZStack(alignment: .top) {
                    Canvas { ctx, canvasSize in
                        drawTrack(ctx, canvasSize, cap: cap, travel: travel)
                    }
                    capView
                        .frame(width: cap.width, height: cap.height)
                        .offset(y: (1 - value) * travel)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            guard isEnabled else { return }
                            if dragStart == nil { dragStart = value }
                            value = clamp((dragStart ?? value) - g.translation.height / travel)
                        }
                        .onEnded { _ in dragStart = nil }
                )
                .background(ScrollWheelCatcher { dy in
                    guard isEnabled else { return }
                    value = clamp(value + dy / 300)
                })
            }
            .frame(width: width, height: height)

            if let onSymbolTap {
                Button(action: onSymbolTap) {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(height: 14)
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
    }

    private func clamp(_ v: Double) -> Double { max(0, min(1, v)) }

    // MARK: Track

    private func drawTrack(_ ctx: GraphicsContext, _ size: CGSize, cap: CGSize, travel: CGFloat) {
        let cx = size.width / 2
        let top = cap.height / 2
        let bottom = top + travel
        let capCenterY = top + (1 - value) * travel

        switch style {
        case .console:
            // Scale ticks either side; long ticks at 0 / 50 / 100 %.
            for i in 0...10 {
                let y = top + travel * (1 - CGFloat(i) / 10)
                let long = i % 5 == 0
                var path = Path()
                path.move(to: CGPoint(x: cx - (long ? 21 : 18), y: y))
                path.addLine(to: CGPoint(x: cx - 9, y: y))
                path.move(to: CGPoint(x: cx + 9, y: y))
                path.addLine(to: CGPoint(x: cx + (long ? 21 : 18), y: y))
                ctx.stroke(path, with: .color(Color.secondary.opacity(long ? 0.8 : 0.45)), lineWidth: 1)
            }
            // Recessed slot.
            let slot = Path(roundedRect: CGRect(x: cx - 3.5, y: top - 2, width: 7, height: travel + 4), cornerRadius: 3.5)
            ctx.fill(slot, with: .color(Color.black.opacity(0.55)))
            ctx.stroke(slot, with: .color(Color.white.opacity(0.08)), lineWidth: 0.5)
            // Level line inside the slot.
            var level = Path()
            level.move(to: CGPoint(x: cx, y: capCenterY))
            level.addLine(to: CGPoint(x: cx, y: bottom))
            ctx.stroke(level, with: .color(tint.opacity(isEnabled ? 0.95 : 0.3)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            if let live = liveLevel, live > 0.01 {
                var meter = Path()
                meter.move(to: CGPoint(x: cx, y: bottom))
                meter.addLine(to: CGPoint(x: cx, y: bottom - travel * min(live, 1)))
                ctx.stroke(meter, with: .color(Color.white.opacity(0.9)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }

        case .studio:
            var rail = Path()
            rail.move(to: CGPoint(x: cx, y: top))
            rail.addLine(to: CGPoint(x: cx, y: bottom))
            ctx.stroke(rail, with: .color(Color.secondary.opacity(0.25)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            var fill = Path()
            fill.move(to: CGPoint(x: cx, y: capCenterY))
            fill.addLine(to: CGPoint(x: cx, y: bottom))
            ctx.stroke(fill, with: .color(tint.opacity(isEnabled ? 1 : 0.35)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            if let live = liveLevel, live > 0.01 {
                var meter = Path()
                meter.move(to: CGPoint(x: cx, y: bottom))
                meter.addLine(to: CGPoint(x: cx, y: bottom - travel * min(live, 1)))
                ctx.stroke(meter, with: .color(Color.white.opacity(0.9)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            // Detent dots at 0 / 25 / 50 / 75 / 100 %.
            for i in 0...4 {
                let y = top + travel * (1 - CGFloat(i) / 4)
                ctx.fill(Path(ellipseIn: CGRect(x: cx + 9, y: y - 1.25, width: 2.5, height: 2.5)),
                         with: .color(Color.secondary.opacity(0.6)))
            }

        case .meter:
            let segments = 16
            let segH = (size.height - CGFloat(segments - 1) * 2) / CGFloat(segments)
            for s in 0..<segments {
                let fraction = (Double(s) + 0.5) / Double(segments)
                let y = size.height - CGFloat(s + 1) * segH - CGFloat(s) * 2
                let rect = CGRect(x: cx - 11, y: y, width: 22, height: segH)
                let color: Color = fraction < 0.6 ? .green : (fraction < 0.85 ? .yellow : .red)
                let fill: Color
                if let live = liveLevel {
                    // Live signal lights LEDs fully; the set level shows as dim LEDs above it.
                    fill = fraction <= live ? color.opacity(isEnabled ? 1 : 0.4)
                         : fraction <= value ? color.opacity(0.28)
                         : Color.secondary.opacity(0.15)
                } else {
                    fill = fraction <= value ? color.opacity(isEnabled ? 0.9 : 0.35) : Color.secondary.opacity(0.15)
                }
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(fill))
            }
        }
    }

    // MARK: Cap

    @ViewBuilder
    private var capView: some View {
        switch style {
        case .console:
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.62)],
                                         startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
                VStack(spacing: 2) {
                    grip
                    grip
                    Rectangle().fill(tint).frame(height: 2)   // coloured index line, like the app icon
                        .shadow(color: .black.opacity(0.4), radius: 0.5, y: 0.5)
                    grip
                    grip
                }
                .padding(.horizontal, 5)
            }
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1.5)

        case .studio:
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(tint, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)

        case .meter:
            Capsule()
                .fill(Color.primary)
                .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
        }
    }

    private var grip: some View {
        Rectangle().fill(Color.black.opacity(0.22)).frame(height: 1)
    }
}
