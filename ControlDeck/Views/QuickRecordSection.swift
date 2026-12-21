import SwiftUI

/// Quick Record section body (header is drawn by the panel): pick a source, watch and adjust its
/// level, record with a scrolling waveform, then save the take as an .m4a.
struct QuickRecordContent: View {
    @ObservedObject var recorder: QuickRecorder
    /// The panel's fader look for the gain control (nil = Vertical Bars).
    var faderStyle: FaderStyle?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // The pickers take the width their names need; the arrow stretches across the gap.
            HStack(spacing: 0) {
                sourcePicker
                    .layoutPriority(1)
                LongArrow()
                    .stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    .frame(minWidth: 14, maxWidth: .infinity)
                    .frame(height: 8)
                    .padding(.horizontal, 14)
                destinationPicker
                    .layoutPriority(1)
            }
            monitorRow
            gainRow
            recordRow
            savedRow
            if let error = recorder.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            recorder.refreshSources()
            recorder.sectionShown = true
        }
        .onDisappear { recorder.sectionShown = false }
    }

    // MARK: Source

    private var sourcePicker: some View {
        Menu {
            Section("Inputs") {
                ForEach(recorder.devices) { source in
                    sourceItem(source)
                }
            }
            Section("Instruments") {
                ForEach(recorder.instrumentSources) { source in
                    sourceItem(source)
                }
            }
            Section("Apps") {
                if recorder.apps.isEmpty {
                    Text("No apps are playing audio")
                }
                ForEach(recorder.apps) { source in
                    sourceItem(source)
                }
            }
        } label: {
            PopUpLabel(icon: sourceIcon, title: recorder.selection?.name ?? "Choose a source…",
                       enabled: !recorder.isRecording)
        }
        // A borderless menu re-draws its label as a native button (full-size icon, system font,
        // no background); the plain button style keeps the custom label as drawn.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(recorder.isRecording)
        .help(recorder.isRecording ? "Stop recording to change the source" : "Choose what to record")
    }

    private var sourceIcon: NSImage {
        recorder.selection.map { recorder.icon(for: $0) } ?? QuickRecorder.symbolTile("waveform")
    }

    // MARK: Destination

    private var destinationPicker: some View {
        Menu {
            ForEach(destinationChoices, id: \.self) { url in
                Button {
                    recorder.setDestination(url)
                } label: {
                    Label { Text(Self.folderName(url)) } icon: { Image(nsImage: Self.menuIcon(Self.folderIcon(url))) }
                }
            }
            Divider()
            Button("Choose Folder…") { recorder.chooseDestination() }
        } label: {
            PopUpLabel(icon: Self.folderIcon(recorder.destination), title: Self.folderName(recorder.destination),
                       enabled: true)
        }
        // A borderless menu re-draws its label as a native button (full-size icon, system font,
        // no background); the plain button style keeps the custom label as drawn.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .help("Where recordings are saved: \(recorder.destination.path)")
    }

    /// The standard folders, plus the current one if it's somewhere else.
    private var destinationChoices: [URL] {
        let standard = QuickRecorder.standardDestinations
        return standard.contains(recorder.destination) ? standard : standard + [recorder.destination]
    }

    private static func folderName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path)
    }

    private static func folderIcon(_ url: URL) -> NSImage {
        NSWorkspace.shared.icon(forFile: url.path)
    }

    private func sourceItem(_ source: QuickRecorder.Source) -> some View {
        Button { recorder.selectionID = source.id } label: {
            Label { Text(source.name) } icon: { Image(nsImage: Self.menuIcon(recorder.icon(for: source))) }
        }
    }

    private static func menuIcon(_ image: NSImage) -> NSImage {
        let small = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
        return small
    }

    // MARK: Monitor and gain

    private var monitorRow: some View {
        HStack(spacing: 8) {
            LEDMeter(meter: recorder.meter)
            if recorder.selection?.isDevice == true {
                Button {
                    recorder.listen.toggle()
                } label: {
                    Image(systemName: recorder.listen ? "headphones.circle.fill" : "headphones.circle")
                        .font(.system(size: 17))
                        .foregroundStyle(recorder.listen ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(recorder.listen ? "Stop listening" : "Listen through your output (use headphones to avoid feedback)")
            }
        }
    }

    private var gainRow: some View {
        HStack(spacing: 8) {
            Text("Gain").font(.caption).foregroundStyle(.secondary)
            MiniFader(value: gainFraction, style: faderStyle, tint: tint, detent: 0.5)
                .help("Gain")
            Text(Self.dbText(recorder.gainDB))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
                .onTapGesture(count: 2) { recorder.gainDB = 0 }
                .help("Double-click to reset to 0 dB")
        }
    }

    /// Gain as 0…1 across the range, with 0 dB in the middle.
    private var gainFraction: Binding<Double> {
        let r = QuickRecorder.gainRange
        return Binding(get: { (recorder.gainDB - r.lowerBound) / (r.upperBound - r.lowerBound) },
                       set: { recorder.gainDB = r.lowerBound + $0 * (r.upperBound - r.lowerBound) })
    }

    private static func dbText(_ db: Double) -> String {
        let rounded = (db * 2).rounded() / 2
        if rounded == 0 { return "0 dB" }
        return String(format: "%@%.1f dB", rounded > 0 ? "+" : "", rounded)
    }

    // MARK: Record

    /// The button is placed by an offset (centre when idle, left otherwise) rather than by
    /// spacers, so it slides; the details beside it fade in and out.
    private var recordRow: some View {
        let idle = recorder.state == .idle
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                details
                    .padding(.leading, 38)
                    .opacity(idle ? 0 : 1)
                RecordButton(mode: buttonMode) {
                    withAnimation(Self.slide) {
                        switch recorder.state {
                        case .idle:      recorder.startRecording()
                        case .recording: recorder.stopRecording()
                        case .recorded:  recorder.togglePlayback()
                        }
                    }
                }
                .disabled(idle && recorder.selection == nil)
                .offset(x: idle ? (geo.size.width - 28) / 2 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
        }
        .frame(height: 28)
        .animation(Self.slide, value: idle)
    }

    private static let slide = Animation.spring(response: 0.4, dampingFraction: 0.85)

    @ViewBuilder private var details: some View {
        HStack(spacing: 10) {
            switch recorder.state {
            case .idle:
                Spacer()
            case .recording(let since):
                WaveformStrip(meter: recorder.meter, color: .red)
                    .frame(height: 26)
                TimelineView(.periodic(from: since, by: 0.5)) { context in
                    Text(RecordFormat.elapsed(context.date.timeIntervalSince(since)))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
            case .recorded(_, let duration):
                TakeOverview(meter: recorder.meter) { recorder.seek(to: $0) }
                    .frame(height: 26)
                Text(RecordFormat.elapsed(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    withAnimation(Self.slide) { recorder.save() }
                } label: {
                    // SF Symbols has no floppy disk, so it's drawn at the trash icon's size.
                    FloppyDisk()
                        .stroke(style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                        .frame(width: 12.5, height: 12.5)
                        .foregroundStyle(.blue)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: .command)
                .help("Save to \(recorder.destination.lastPathComponent) as an .m4a file")
                .accessibilityLabel("Save")
                Button {
                    withAnimation(Self.slide) { recorder.discard() }
                } label: {
                    Image(systemName: "trash").foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Discard the recording")
            }
        }
    }

    private var buttonMode: RecordButton.Mode {
        switch recorder.state {
        case .idle:      return .record
        case .recording: return .stopRecording
        case .recorded:  return recorder.isPlaying ? .stopPlayback : .play
        }
    }

    /// After a save: where it went, with a way to find it.
    @ViewBuilder private var savedRow: some View {
        if recorder.state == .idle, let saved = recorder.lastSaved {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Saved to \(saved.deletingLastPathComponent().lastPathComponent)")
                    .foregroundStyle(.secondary)
                Button("Show in Finder") { recorder.revealLastSaved() }
                    .buttonStyle(.link)
            }
            .font(.caption)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Compact label for the source and destination menus: small icon, name, and a chevron.
private struct PopUpLabel: View {
    let icon: NSImage
    let title: String
    let enabled: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.down")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(.secondary)
                .opacity(enabled ? 1 : 0.4)
        }
        .font(.system(size: 10.5))
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Pieces

/// LED level meter: one row per channel (two for stereo), green to amber to red, with a
/// peak-hold LED.
private struct LEDMeter: View {
    @ObservedObject var meter: QuickRecorder.Meter
    private static let segments = 28

    var body: some View {
        let rows = max(meter.levels.count, 1)
        Canvas { ctx, size in
            let gap: CGFloat = 1.5, rowGap: CGFloat = 2
            let n = Self.segments
            let segW = (size.width - CGFloat(n - 1) * gap) / CGFloat(n)
            let rowH = (size.height - CGFloat(rows - 1) * rowGap) / CGFloat(rows)
            for r in 0..<rows {
                let level = r < meter.levels.count ? meter.levels[r] : 0
                let hold = r < meter.holds.count ? meter.holds[r] : 0
                let holdIndex = hold > 0.02 ? min(n - 1, Int(hold * Double(n))) : -1
                for s in 0..<n {
                    let fraction = (Double(s) + 0.5) / Double(n)
                    let color: Color = fraction < 0.65 ? .green : (fraction < 0.87 ? .yellow : .red)
                    let lit = fraction <= level || s == holdIndex
                    let rect = CGRect(x: CGFloat(s) * (segW + gap), y: CGFloat(r) * (rowH + rowGap),
                                      width: segW, height: rowH)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1),
                             with: .color(lit ? color : color.opacity(0.13)))
                }
            }
        }
        .frame(height: rows == 1 ? 6 : 10)
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue(meter.levels.map { "\(Int($0 * 100)) percent" }.joined(separator: ", "))
    }
}

/// The recording's recent peaks as bars that scroll in from the right.
private struct WaveformStrip: View {
    @ObservedObject var meter: QuickRecorder.Meter
    let color: Color

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 3
            let count = Int(size.width / step)
            let samples = meter.waveform.suffix(count)
            var x = size.width - CGFloat(samples.count) * step
            let mid = size.height / 2
            for peak in samples {
                // Square root so quiet passages still show some movement.
                let h = max(1.5, CGFloat(peak.squareRoot()) * size.height)
                context.fill(Path(roundedRect: CGRect(x: x, y: mid - h / 2, width: 2, height: h), cornerRadius: 1),
                             with: .color(color))
                x += step
            }
            // Centre line for the stretch not yet filled.
            if x > 0 || samples.isEmpty {
                let line = Path(CGRect(x: 0, y: mid - 0.5, width: size.width - CGFloat(samples.count) * step, height: 1))
                context.fill(line, with: .color(color.opacity(0.35)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The whole take as bars, the played part in the accent colour; click or drag to jump.
private struct TakeOverview: View {
    @ObservedObject var meter: QuickRecorder.Meter
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let step: CGFloat = 3
                let count = max(Int(size.width / step), 1)
                let take = meter.take
                let mid = size.height / 2
                let playedX = size.width * meter.progress
                for b in 0..<count {
                    // Loudest peak in this bar's slice of the take.
                    let lo = take.count * b / count, hi = max(take.count * (b + 1) / count, lo + 1)
                    let peak = lo < take.count ? take[lo..<min(hi, take.count)].max() ?? 0 : 0
                    let h = max(1.5, CGFloat(peak.squareRoot()) * size.height)
                    let x = CGFloat(b) * step
                    context.fill(Path(roundedRect: CGRect(x: x, y: mid - h / 2, width: 2, height: h), cornerRadius: 1),
                                 with: .color(x < playedX ? Color.accentColor : Color.secondary.opacity(0.6)))
                }
                if meter.progress > 0 {
                    context.fill(Path(CGRect(x: playedX - 0.75, y: 0, width: 1.5, height: size.height)),
                                 with: .color(Color.primary.opacity(0.8)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                seek(max(0, min(1, g.location.x / max(geo.size.width, 1))))
            })
        }
        .help("Click to jump to a point in the recording")
        .accessibilityElement()
        .accessibilityLabel("Recording")
        .accessibilityValue("\(Int(meter.progress * 100)) percent played")
    }
}

/// Round record button; a red square inside while recording.
private struct RecordButton: View {
    enum Mode { case record, stopRecording, play, stopPlayback }
    let mode: Mode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Every glyph is always there and only fades, so they all travel with the ring when
            // the button slides (a glyph swapped in would appear at its destination instead).
            ZStack {
                Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.5)
                Circle().fill(Color.red).frame(width: 16, height: 16)
                    .opacity(mode == .record ? 1 : 0)
                RoundedRectangle(cornerRadius: 3).fill(Color.red).frame(width: 11, height: 11)
                    .opacity(mode == .stopRecording ? 1 : 0)
                Image(systemName: "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .opacity(mode == .play ? 1 : 0)
                RoundedRectangle(cornerRadius: 2.5).fill(Color.white).frame(width: 10, height: 10)
                    .opacity(mode == .stopPlayback ? 1 : 0)
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch mode {
        case .record:        return "Start recording"
        case .stopRecording: return "Stop recording"
        case .play:          return "Play the recording"
        case .stopPlayback:  return "Stop playing"
        }
    }
}

/// Collapsed header: a red dot and the elapsed time while recording, or a note that a take is
/// waiting to be saved.
struct QuickRecordBadge: View {
    @ObservedObject var recorder: QuickRecorder

    var body: some View {
        switch recorder.state {
        case .idle:
            EmptyView()
        case .recording(let since):
            HStack(spacing: 4) {
                Circle().fill(Color.red).frame(width: 7, height: 7)
                TimelineView(.periodic(from: since, by: 0.5)) { context in
                    Text(RecordFormat.elapsed(context.date.timeIntervalSince(since)))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
            }
        case .recorded:
            Text("Unsaved")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

enum RecordFormat {
    /// Elapsed time as m:ss (h:mm:ss past an hour), counting whole seconds that have passed.
    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Outline of a 3.5" floppy disk: body with a clipped corner, the metal shutter, and the label.
private struct FloppyDisk: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.08, 0))
        path.addLine(to: p(0.78, 0))
        path.addLine(to: p(1, 0.22))
        path.addLine(to: p(1, 0.92))
        path.addQuadCurve(to: p(0.92, 1), control: p(1, 1))
        path.addLine(to: p(0.08, 1))
        path.addQuadCurve(to: p(0, 0.92), control: p(0, 1))
        path.addLine(to: p(0, 0.08))
        path.addQuadCurve(to: p(0.08, 0), control: p(0, 0))
        // Shutter.
        path.addRect(CGRect(origin: p(0.26, 0), size: CGSize(width: r.width * 0.44, height: r.height * 0.3)))
        // Label.
        path.addRoundedRect(in: CGRect(origin: p(0.2, 0.56), size: CGSize(width: r.width * 0.6, height: r.height * 0.44)),
                            cornerSize: CGSize(width: 1, height: 1))
        return path
    }
}

/// A right arrow with a long tail.
private struct LongArrow: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.move(to: CGPoint(x: r.maxX - r.height / 2, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX - r.height / 2, y: r.maxY))
        return p
    }
}
