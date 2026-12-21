import SwiftUI

/// Temperature → thermometer fill (20…100 °C) and colour.
enum TempStyle {
    static func fraction(_ c: Double) -> Double { max(0, min(1, (c - 20) / 80)) }

    static func color(_ c: Double) -> Color {
        switch c {
        case ..<40: return .blue
        case ..<60: return .green
        case ..<75: return .yellow
        case ..<90: return .orange
        default: return .red
        }
    }

    /// "52°" in the user's unit (°F for US locales).
    static func text(_ c: Double) -> String {
        let value = Locale.current.measurementSystem == .us ? c * 9 / 5 + 32 : c
        return "\(Int(value.rounded()))°"
    }

    static func unit() -> String { Locale.current.measurementSystem == .us ? "°F" : "°C" }
}

/// Vertical thermometer: tube with a bulb, coloured fill rising from the bulb, quarter ticks.
struct Thermometer: View {
    let celsius: Double
    var tube: CGFloat = 8
    var bulb: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let cx = geo.size.width / 2
            let bulbY = geo.size.height - bulb / 2
            let tubeTop = tube / 2
            let tubeLength = bulbY - tubeTop
            let fillLength = tubeLength * TempStyle.fraction(celsius)
            let color = TempStyle.color(celsius)
            ZStack {
                // Glass
                Capsule()
                    .fill(Color.secondary.opacity(0.18))
                    .frame(width: tube, height: tubeLength + tube)
                    .position(x: cx, y: tubeTop + tubeLength / 2)
                Circle()
                    .fill(Color.secondary.opacity(0.18))
                    .frame(width: bulb, height: bulb)
                    .position(x: cx, y: bulbY)
                // Mercury
                Capsule()
                    .fill(color.gradient)
                    .frame(width: tube - 3, height: fillLength + tube)
                    .position(x: cx, y: bulbY - fillLength / 2)
                Circle()
                    .fill(color.gradient)
                    .frame(width: bulb - 4, height: bulb - 4)
                    .position(x: cx, y: bulbY)
                // Ticks at 40, 60, 80 °C
                ForEach([40.0, 60.0, 80.0], id: \.self) { t in
                    Rectangle()
                        .fill(Color.secondary.opacity(0.6))
                        .frame(width: 3, height: 0.8)
                        .position(x: cx + tube / 2 + 3, y: bulbY - tubeLength * TempStyle.fraction(t))
                }
            }
            .animation(.easeOut(duration: 0.15), value: celsius)
        }
    }
}

/// Expanded Temps section body: a row of thermometers with labels and values, then a row of the fans that are running.
struct TempsSectionContent: View {
    @ObservedObject var temps: TempMonitor
    @AppStorage("cpuTempInMenuBar") private var inMenuBar = false

    var body: some View {
        if temps.readings.isEmpty {
            Text(temps.isAvailable ? "Reading sensors…" : "Temperature sensors aren't available on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            // Stopped fans are hidden; numbering still counts every fan so "Fan 2" stays "Fan 2".
            let running = temps.fans.filter { $0.rpm >= 1 }
            VStack(spacing: 10) {
                thermometers
                if !running.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(running) { fan in
                            FanTile(fan: fan, label: temps.fans.count > 1 ? "Fan \(fan.id + 1)" : "Fan")
                        }
                    }
                }
            }
        }
    }

    private var thermometers: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(temps.readings) { reading in
                let isCPU = reading.id == "cpu"
                let column = VStack(spacing: 4) {
                    Thermometer(celsius: reading.celsius)
                        .frame(width: 26, height: 66)
                    Text(TempStyle.text(reading.celsius))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isCPU && inMenuBar ? Color.accentColor : Color.primary)
                    HStack(spacing: 2) {
                        Text(reading.label)
                        if isCPU && inMenuBar { Image(systemName: "menubar.rectangle") }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                if isCPU {
                    Button { inMenuBar.toggle() } label: { column }
                        .buttonStyle(.plain)
                        .help(inMenuBar ? "CPU \(TempStyle.text(reading.celsius)) — click to remove from the menu bar"
                                        : "CPU \(TempStyle.text(reading.celsius)) — click to show in the menu bar")
                } else {
                    column.help("\(reading.label): \(TempStyle.text(reading.celsius))\(TempStyle.unit().dropFirst())")
                }
            }
        }
    }
}

/// Collapsed Temps header: small CPU thermometer + value.
struct CPUTempBadge: View {
    @ObservedObject var temps: TempMonitor
    @AppStorage("cpuTempInMenuBar") private var inMenuBar = false

    var body: some View {
        if let cpu = temps.cpu {
            Button { inMenuBar.toggle() } label: {
                HStack(spacing: 4) {
                    Thermometer(celsius: cpu.celsius, tube: 5, bulb: 10)
                        .frame(width: 12, height: 23)
                    Text(TempStyle.text(cpu.celsius))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(inMenuBar ? Color.accentColor : Color.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(inMenuBar ? "CPU temperature — click to remove from the menu bar"
                            : "CPU temperature — click to show in the menu bar")
        }
    }
}

// MARK: - Fans

/// Four-blade propeller with a hub, separated from the blades by a thin cut-out ring.
struct FanShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Drawn in a 100×100 box centred on the origin, then scaled into `rect`.
        var blade = Path()
        blade.move(to: CGPoint(x: 5, y: -15))
        blade.addCurve(to: CGPoint(x: -12, y: -47), control1: CGPoint(x: 9, y: -27), control2: CGPoint(x: 4, y: -44))
        blade.addCurve(to: CGPoint(x: -31, y: -27), control1: CGPoint(x: -27, y: -49), control2: CGPoint(x: -36, y: -38))
        blade.addCurve(to: CGPoint(x: -5, y: -15), control1: CGPoint(x: -26, y: -17), control2: CGPoint(x: -13, y: -14))
        blade.closeSubpath()

        var blades = Path()
        for i in 0..<4 {
            blades.addPath(blade, transform: CGAffineTransform(rotationAngle: CGFloat(i) * .pi / 2))
        }
        let ring = Path(ellipseIn: CGRect(x: -19.5, y: -19.5, width: 39, height: 39))
        let hub = Path(ellipseIn: CGRect(x: -12, y: -12, width: 24, height: 24))
        let shape = blades.subtracting(ring).union(hub)

        let scale = min(rect.width, rect.height) / 100
        return shape.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale))
    }
}

/// Fan icon spinning at a speed that follows the fan's load. Stopped fans stand still.
struct SpinningFan: View {
    let load: Double
    let isRunning: Bool
    @Environment(\.panelSkin) private var skin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = Spin()

    /// Integrates angle across frames so speed changes don't make the blades jump.
    private final class Spin {
        var angle = 0.0
        var speed = 0.0          // revolutions per second, eased toward the target
        var last: Date?
        func advance(to now: Date, target: Double) -> Double {
            let dt = last.map { min(0.1, now.timeIntervalSince($0)) } ?? 0
            last = now
            speed += (target - speed) * min(1, dt * 2.5)
            angle = (angle + speed * 360 * dt).truncatingRemainder(dividingBy: 360)
            return angle
        }
    }

    private var color: Color {
        switch skin {
        case .standard: return .secondary
        case .metal:    return Color(white: 0.24)
        case .wood:     return Color(red: 0.90, green: 0.83, blue: 0.67)
        }
    }

    var body: some View {
        // A real fan's 2,000–6,500 rpm would only blur, so the icon turns at 0.6–3 rev/s.
        let target = isRunning && !reduceMotion ? 0.6 + 2.4 * load : 0
        TimelineView(.animation(minimumInterval: 1 / 30, paused: target == 0 && spin.speed < 0.01)) { context in
            FanShape()
                .fill(color)
                .rotationEffect(.degrees(spin.advance(to: context.date, target: target)))
        }
    }
}

/// One fan: spinning icon, name and speed. Sized to its content; the row centres it under the thermometers.
struct FanTile: View {
    let fan: TempMonitor.Fan
    let label: String
    @Environment(\.panelSkin) private var skin

    var body: some View {
        HStack(spacing: 8) {
            SpinningFan(load: fan.load, isRunning: fan.rpm >= 1)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(fan.rpm >= 1 ? "\(Int(fan.rpm.rounded()).formatted()) rpm" : "Off")
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            // Room for "6,550 rpm" so the tile doesn't resize as the speed changes.
            .frame(minWidth: 62, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(skin == .standard ? Color.secondary.opacity(0.1)
                                                                            : Color.black.opacity(skin == .wood ? 0.22 : 0.08)))
        .help(fan.rpm >= 1 ? "\(label): \(Int(fan.rpm.rounded()).formatted()) rpm (range \(Int(fan.minRPM))–\(Int(fan.maxRPM)))"
                           : "\(label) is off")
    }
}
