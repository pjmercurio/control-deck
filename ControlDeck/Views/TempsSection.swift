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

/// Expanded Temps section body: a row of thermometers with labels and values.
struct TempsSectionContent: View {
    @ObservedObject var temps: TempMonitor
    @AppStorage("cpuTempInMenuBar") private var inMenuBar = false

    var body: some View {
        if temps.readings.isEmpty {
            Text(temps.isAvailable ? "Reading sensors…" : "Temperature sensors aren't available on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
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
