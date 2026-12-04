import SwiftUI
import Charts

enum ProcessorView: String, CaseIterable, Identifiable {
    case cpu = "CPU", gpu = "GPU"
    var id: String { rawValue }
}

/// "CPU & GPU" section body (header is drawn by the panel). A segmented toggle picks the view.
struct CPUSectionContent: View {
    @ObservedObject var cpu: CPUMonitor
    @AppStorage("processorView") private var mode: ProcessorView = .cpu

    private let userColor = Color.blue
    private let systemColor = Color.red

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $mode) {
                ForEach(ProcessorView.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            switch mode {
            case .cpu:
                totals
                chart
                coreBars
                topApps
            case .gpu:
                if cpu.gpuHistory.isEmpty {
                    Text("GPU statistics aren't available on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    gpuTotals
                    gpuChart
                    gpuInfo
                }
            }
        }
    }

    // MARK: GPU

    private let gpuColor = Color.purple
    private let rendererColor = Color.pink

    private var gpuTotals: some View {
        let g = cpu.currentGPU
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(percent(g?.device ?? 0))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
            VStack(alignment: .leading, spacing: 1) {
                legend(rendererColor, "Renderer", g?.renderer ?? 0)
                legend(Color.secondary, "Tiler", g?.tiler ?? 0)
            }
            Spacer()
            if let bytes = cpu.gpuMemoryInUse {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("Memory").font(.caption2).foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory))
                        .font(.caption.monospacedDigit())
                }
                .help("GPU memory in use (shared with the system)")
            }
        }
    }

    private var gpuChart: some View {
        let samples = cpu.gpuHistory
        let offset = CPUMonitor.historyLength - samples.count
        return Chart {
            ForEach(Array(samples.enumerated()), id: \.element.id) { i, s in
                AreaMark(x: .value("Time", offset + i), y: .value("GPU", s.device * 100))
                    .foregroundStyle(gpuColor.gradient.opacity(0.8))
                    .interpolationMethod(.monotone)
            }
            ForEach(Array(samples.enumerated()), id: \.element.id) { i, s in
                LineMark(x: .value("Time", offset + i), y: .value("Renderer", s.renderer * 100),
                         series: .value("Series", "Renderer"))
                    .foregroundStyle(rendererColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.2))
                    .interpolationMethod(.monotone)
            }
        }
        .chartXScale(domain: 0...(CPUMonitor.historyLength - 1))
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.25))
            }
        }
        .chartLegend(.hidden)
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var gpuInfo: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu.fill").font(.caption2).foregroundStyle(.secondary)
            Text([cpu.gpuName, cpu.gpuCoreCount.map { "\($0)-core GPU" }].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Totals

    private var totals: some View {
        let user = cpu.current?.user ?? 0
        let system = cpu.current?.system ?? 0
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(percent(user + system))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
            VStack(alignment: .leading, spacing: 1) {
                legend(userColor, "User", user)
                legend(systemColor, "System", system)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("Load").font(.caption2).foregroundStyle(.secondary)
                Text(cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: "  "))
                    .font(.caption.monospacedDigit())
            }
            .help("Load average over 1, 5 and 15 minutes")
        }
    }

    private func legend(_ color: Color, _ label: String, _ value: Double) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(label) \(percent(value))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    // MARK: Chart

    private struct Point: Identifiable {
        let id: String
        let x: Int
        let value: Double
        let series: String
    }

    private var chart: some View {
        // Pad to a fixed 60 s window so the chart scrolls right-to-left from the start.
        let samples = cpu.history
        let offset = CPUMonitor.historyLength - samples.count
        let points = samples.enumerated().flatMap { i, s in
            [Point(id: "s\(s.id)", x: offset + i, value: s.system * 100, series: "System"),
             Point(id: "u\(s.id)", x: offset + i, value: s.user * 100, series: "User")]
        }
        return Chart(points) { p in
            AreaMark(x: .value("Time", p.x), y: .value("CPU", p.value), stacking: .standard)
                .foregroundStyle(by: .value("Kind", p.series))
                .interpolationMethod(.monotone)
        }
        .chartForegroundStyleScale(["System": systemColor.gradient, "User": userColor.gradient])
        .chartXScale(domain: 0...(CPUMonitor.historyLength - 1))
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.25))
            }
        }
        .chartLegend(.hidden)
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Cores

    private var coreBars: some View {
        let eCount = cpu.efficiencyCoreCount
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(cpu.cores.enumerated()), id: \.offset) { index, load in
                    // Apple Silicon lists efficiency cores first.
                    let isEfficiency = index < eCount
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.15))
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill((isEfficiency ? Color.teal : Color.green).gradient)
                            .frame(height: max(1, 22 * load))
                    }
                    .frame(height: 22)
                    .frame(maxWidth: .infinity)
                    .help("\(isEfficiency ? "Efficiency" : "Performance") core \(index + 1): \(percent(load))")
                }
            }
            if eCount > 0 {
                HStack(spacing: 8) {
                    coreLegend(.teal, "\(eCount) Efficiency")
                    coreLegend(.green, "\(max(cpu.cores.count - eCount, 0)) Performance")
                }
            }
        }
    }

    private func coreLegend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 6, height: 6)
            Text(text).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: Top apps

    @AppStorage("collapsedSections") private var collapsedRaw = ""
    private var topAppsCollapsed: Bool { CollapsedSections.contains(collapsedRaw, "topApps") }

    private var topApps: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    collapsedRaw = CollapsedSections.toggled(collapsedRaw, "topApps")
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
            .onAppear { cpu.wantsProcesses = !topAppsCollapsed }
            .onChange(of: topAppsCollapsed) { _, collapsed in cpu.wantsProcesses = !collapsed }

            if !topAppsCollapsed {
            if cpu.topApps.isEmpty {
                Text("Measuring…").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(cpu.topApps) { app in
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
                    Text(String(format: "%.1f%%", app.percent))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            }
        }
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}
