import SwiftUI

/// Bottom-of-panel battery section: graphic, charge, status line, and a two-column stats grid.
struct BatterySection: View {
    let info: BatteryInfo
    var collapseID: String? = nil
    /// When set, the expanded view gets a "Show in Menu Bar" toggle (and battery icon size).
    var inMenuBar: Binding<Bool>? = nil
    /// Right-clicking the header offers to move the section to its own menu bar item.
    var detachable = false
    @AppStorage("collapsedSections") private var collapsedRaw = ""
    @AppStorage("batteryIconSize") private var batteryIconSize: Double = 18
    @AppStorage("batteryIconStyle") private var batteryStyle: BatteryIconStyle = .glass

    private var level: BatteryLevel {
        BatteryLevel(percent: info.percent, charging: info.isCharging,
                     pluggedIn: info.isPluggedIn, lowPower: info.lowPowerMode)
    }

    private var collapsed: Bool { collapseID.map { CollapsedSections.contains(collapsedRaw, $0) } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let collapseID {
                    CollapseTitle(title: "Battery", id: collapseID, icon: .symbol("battery.100percent"))
                } else {
                    Text("Battery").font(.headline)
                }
                Spacer()
                if collapsed {
                    // Small monochrome battery in the system style showing the level; the bolt (or plug)
                    // is overlaid in green since a template image can only be one colour.
                    let plain = BatteryLevel(percent: info.percent, charging: false, pluggedIn: false,
                                             lowPower: info.lowPowerMode)
                    Image(nsImage: BatteryIcon.image(plain, style: .system, showPercent: false, height: 16))
                        .renderingMode(.template)
                        .foregroundStyle(.primary)
                        .overlay {
                            if info.isCharging || info.isPluggedIn {
                                Image(systemName: info.isCharging ? "bolt.fill" : "powerplug.fill")
                                    .font(.system(size: 9, weight: .black))
                                    .foregroundStyle(.green)
                                    .shadow(color: .black.opacity(0.6), radius: 0.6)
                                    .offset(x: -1.2)   // centre on the battery body, not the nub
                            }
                        }
                        .help(info.isCharging ? "\(info.percent)%, charging" : "\(info.percent)%")
                }
                Menu {
                    Picker("Battery Style", selection: $batteryStyle) {
                        ForEach(BatteryIconStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    Button("View in System Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } label: {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Battery settings")
            }
            .frame(height: 20)   // same as the panel's other section headers
            .contentShape(Rectangle())
            .contextMenu {
                if detachable {
                    Button("Move to Menu Bar") { DetachableSection.battery.setDetached(true) }
                }
            }

            if !collapsed {
            HStack(spacing: 14) {
                BatteryGraphic(percent: info.percent, charging: info.isCharging,
                               pluggedIn: info.isPluggedIn, lowPower: info.lowPowerMode)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(info.percent)%")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(statusLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            let stats = self.stats
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: stats.count, by: 2)), id: \.self) { i in
                    GridRow {
                        StatCell(stat: stats[i])
                        if i + 1 < stats.count { StatCell(stat: stats[i + 1]) } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    }
                }
            }

            if let inMenuBar {
                HStack(spacing: 8) {
                    Toggle("Show in Menu Bar", isOn: inMenuBar)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.caption)
                    Spacer()
                    if inMenuBar.wrappedValue {
                        // Battery has its own size, independent of the main Icon Size.
                        Picker("Size", selection: $batteryIconSize) {
                            Text("S").tag(14.0)
                            Text("M").tag(16.0)
                            Text("L").tag(18.0)
                            Text("XL").tag(20.0)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.mini)
                        .frame(width: 112)
                        .help("Battery size in the menu bar")
                    }
                }
                .padding(.top, 2)
            }
            }
        }
    }

    // MARK: Text

    private var statusLine: String {
        if info.isPluggedIn {
            if info.isCharged { return "Fully charged" }
            if info.isCharging {
                if let m = info.minutesToFull { return "Charging, \(Self.duration(m)) until full" }
                return "Charging"
            }
            return "Plugged in, not charging"
        }
        if let m = info.minutesToEmpty { return "On battery, \(Self.duration(m)) left" }
        return "On battery, estimating time left…"
    }

    private static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    struct Stat: Identifiable {
        let symbol: String
        let label: String
        let value: String
        var id: String { label }
    }

    private var stats: [Stat] {
        var s: [Stat] = []
        if let w = info.batteryWatts, abs(w) >= 0.05 {
            s.append(Stat(symbol: w >= 0 ? "arrow.down.to.line" : "bolt",
                          label: w >= 0 ? "Into battery" : "Battery drain",
                          value: String(format: "%.1f W", abs(w))))
        }
        if info.isPluggedIn, let p = info.systemPowerIn {
            s.append(Stat(symbol: "powerplug", label: "From adapter", value: String(format: "%.1f W", p)))
        }
        if info.isPluggedIn, let a = info.adapterWatts {
            s.append(Stat(symbol: "powerplug.portrait", label: "Adapter", value: "\(a) W"))
        }
        if let h = info.healthPercent {
            let condition = info.condition.map { $0 == "Good" ? "Normal" : $0 } ?? ""
            s.append(Stat(symbol: "heart", label: "Health",
                          value: condition.isEmpty ? "\(h)%" : "\(h)% · \(condition)"))
        }
        if let c = info.cycleCount {
            s.append(Stat(symbol: "arrow.triangle.2.circlepath", label: "Cycles", value: "\(c)"))
        }
        if let t = info.temperatureC {
            let formatter = MeasurementFormatter()
            formatter.numberFormatter.maximumFractionDigits = 1
            formatter.unitOptions = .providedUnit
            let local = Locale.current.measurementSystem == .us
                ? Measurement(value: t, unit: UnitTemperature.celsius).converted(to: .fahrenheit)
                : Measurement(value: t, unit: UnitTemperature.celsius)
            s.append(Stat(symbol: "thermometer.medium", label: "Temperature", value: formatter.string(from: local)))
        }
        if let v = info.voltage {
            s.append(Stat(symbol: "bolt.horizontal", label: "Voltage", value: String(format: "%.2f V", v)))
        }
        s.append(Stat(symbol: "leaf", label: "Low Power Mode", value: info.lowPowerMode ? "On" : "Off"))
        return s
    }
}

private struct StatCell: View {
    let stat: BatterySection.Stat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: stat.symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .center)
            VStack(alignment: .leading, spacing: 1) {
                Text(stat.label).font(.caption2).foregroundStyle(.secondary)
                Text(stat.value).font(.caption.weight(.medium)).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Horizontal battery: outlined body, gradient fill to the charge level, terminal nub,
/// and a bolt (charging) or plug (plugged in, not charging) overlay.
struct BatteryGraphic: View {
    let percent: Int
    let charging: Bool
    let pluggedIn: Bool
    let lowPower: Bool

    private var fillColor: Color {
        if lowPower { return .yellow }
        if percent <= 10 && !pluggedIn { return .red }
        if percent <= 20 && !pluggedIn { return .orange }
        return .green
    }

    var body: some View {
        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.4), lineWidth: 2)
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(fillColor.gradient)
                        .frame(width: max(5, geo.size.width * CGFloat(min(max(percent, 0), 100)) / 100))
                }
                .padding(4)
            }
            .frame(width: 72, height: 34)
            .overlay {
                if charging || pluggedIn {
                    Image(systemName: charging ? "bolt.fill" : "powerplug.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1.5)
                }
            }

            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                   bottomTrailingRadius: 2.5, topTrailingRadius: 2.5)
                .fill(Color.primary.opacity(0.4))
                .frame(width: 4, height: 12)
        }
        .animation(.easeOut(duration: 0.3), value: percent)
        .accessibilityElement()
        .accessibilityLabel("Battery \(percent) percent\(charging ? ", charging" : "")")
    }
}
