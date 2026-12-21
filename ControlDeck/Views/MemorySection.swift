import SwiftUI
import Charts

/// "Memory" section body (header is drawn by the panel): used/total with pressure, a breakdown bar,
/// the pressure history, swap, and the apps using the most memory.
struct MemorySectionContent: View {
    @ObservedObject var memory: MemoryMonitor

    private let appColor = Color.blue
    private let wiredColor = Color.orange
    private let compressedColor = Color.purple
    private let cachedColor = Color.secondary.opacity(0.45)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            totals
            breakdown
            chart
            topApps
        }
    }

    // MARK: Totals

    private var totals: some View {
        let s = memory.snapshot
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(MemoryFormat.gb(s.used))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text("of \(MemoryFormat.gb(s.total))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("Pressure").font(.caption2).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Circle().fill(MemoryFormat.color(memory.pressure)).frame(width: 6, height: 6)
                    Text("\(memory.pressure.title) · \(Int((memory.currentPressure * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                }
            }
            .help("Memory pressure: how hard macOS is working to free up memory. Normal is green.")
        }
    }

    // MARK: Breakdown

    private var breakdown: some View {
        let s = memory.snapshot
        let total = Double(max(s.total, 1))
        let parts: [(Color, UInt64)] = [(appColor, s.app), (wiredColor, s.wired),
                                        (compressedColor, s.compressed), (cachedColor, s.cached)]
        return VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        Rectangle()
                            .fill(part.0)
                            .frame(width: max(0, geo.size.width * Double(part.1) / total - 1))
                    }
                    Spacer(minLength: 0)
                }
                .background(Color.secondary.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 8)
            .animation(.easeOut(duration: 0.2), value: s)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                GridRow {
                    legend(appColor, "App", s.app, help: "Memory used by apps and their processes")
                    legend(wiredColor, "Wired", s.wired, help: "Memory macOS keeps in place and can't compress")
                }
                GridRow {
                    legend(compressedColor, "Compressed", s.compressed, help: "Memory squeezed to make room")
                    legend(cachedColor, "Cached", s.cached, help: "Recently used files; freed when apps need room")
                }
                if s.swapTotal > 0 {
                    GridRow {
                        legend(nil, "Swap", s.swapUsed, help: "Memory moved to disk. Rising swap means RAM is tight.")
                        Color.clear.frame(height: 1)
                    }
                }
            }
        }
    }

    private func legend(_ color: Color?, _ label: String, _ bytes: UInt64, help: String) -> some View {
        HStack(spacing: 4) {
            if let color {
                RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 7, height: 7)
            } else {
                Image(systemName: "externaldrive").font(.system(size: 7)).foregroundStyle(.secondary).frame(width: 7)
            }
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(MemoryFormat.gb(bytes)).font(.caption2.monospacedDigit())
        }
        .help(help)
    }

    // MARK: Pressure chart

    private var chart: some View {
        // Pad to a fixed window so the chart scrolls right-to-left from the start, like the CPU chart.
        let samples = memory.history
        let offset = MemoryMonitor.historyLength - samples.count
        return Chart {
            ForEach(Array(samples.enumerated()), id: \.element.id) { i, s in
                // Explicit rectangles: BarMark's ratio width collapses to nothing on a numeric x scale.
                let x = Double(offset + i)
                RectangleMark(xStart: .value("Start", x - 0.4), xEnd: .value("End", x + 0.4),
                              yStart: .value("Base", 0), yEnd: .value("Pressure", s.percent * 100))
                    .foregroundStyle(MemoryFormat.color(s.level).gradient)
            }
        }
        .chartXScale(domain: -0.5...(Double(MemoryMonitor.historyLength) - 0.5))
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.25))
            }
        }
        .chartLegend(.hidden)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .help("Memory pressure over the last 2 minutes")
    }

    // MARK: Top apps

    @AppStorage("collapsedSections") private var collapsedRaw = ""
    private var topAppsCollapsed: Bool { CollapsedSections.contains(collapsedRaw, "memTopApps") }

    private var topApps: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    collapsedRaw = CollapsedSections.toggled(collapsedRaw, "memTopApps")
                }
            } label: {
                HStack(spacing: 4) {
                    Text("Top Apps").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(topAppsCollapsed ? 0 : 90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(topAppsCollapsed ? "Show top apps" : "Hide top apps")
            // Per-process scanning only runs while this list is visible.
            .onAppear { memory.wantsProcesses = !topAppsCollapsed }
            .onChange(of: topAppsCollapsed) { _, collapsed in memory.wantsProcesses = !collapsed }

            if !topAppsCollapsed {
                if memory.topApps.isEmpty {
                    Text("Measuring…").font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(memory.topApps) { app in
                    HStack(spacing: 6) {
                        Group {
                            if let icon = app.icon {
                                Image(nsImage: icon).resizable()
                            } else {
                                Image(systemName: "gearshape.fill").resizable().scaledToFit().padding(2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 16, height: 16)
                        Text(app.name).font(.caption).lineLimit(1)
                        Spacer()
                        Text(MemoryFormat.gb(app.bytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Collapsed Memory header: a needle gauge showing memory pressure.
struct MemoryGaugeBadge: View {
    @ObservedObject var memory: MemoryMonitor

    var body: some View {
        VStack(spacing: 0) {
            NeedleGauge(value: memory.currentPressure)
                .frame(width: 30, height: 17)
            Text("MEM")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .help("Memory pressure: \(memory.pressure.title), \(Int((memory.currentPressure * 100).rounded()))% · "
              + "\(MemoryFormat.gb(memory.snapshot.used)) of \(MemoryFormat.gb(memory.snapshot.total)) used")
    }
}

enum MemoryFormat {
    /// "12.4 GB", "512 MB".
    static func gb(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 1 { return String(format: gb >= 100 ? "%.0f GB" : "%.1f GB", gb) }
        return "\(Int((Double(bytes) / 1_048_576).rounded())) MB"
    }

    static func color(_ level: MemoryMonitor.Pressure) -> Color {
        switch level {
        case .normal:   return .green
        case .warning:  return .yellow
        case .critical: return .red
        }
    }
}
