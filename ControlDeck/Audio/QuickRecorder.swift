import AppKit
import AVFoundation
import CoreAudio

/// Quick Record: capture one source (an input device, or an app's audio through a Core Audio
/// process tap), show its level, optionally play a mic back through the output, and record it to
/// an AAC (.m4a) file that the user then saves wherever they like.
///
/// Capture runs only while there's a reason to: the section is on screen in an open panel (for
/// the live monitor), or a recording is in progress (which carries on with the panel closed).
final class QuickRecorder: ObservableObject {
    static let shared = QuickRecorder()

    // MARK: Sources

    struct Source: Identifiable, Hashable {
        enum Kind: Hashable { case device(uid: String), app(bundleID: String), drums, piano }
        let kind: Kind
        let name: String
        /// SF Symbol for devices; apps use their icon.
        let symbol: String
        var id: String {
            switch kind {
            case .device(let uid): return "device:" + uid
            case .app(let bundleID): return "app:" + bundleID
            case .drums: return "drums"
            case .piano: return "piano"
            }
        }
        var isApp: Bool { if case .app = kind { return true } else { return false } }
        /// Only an input device can be listened to; apps and the Drum Set are already audible.
        var isDevice: Bool { if case .device = kind { return true } else { return false } }
    }

    enum State: Equatable {
        case idle
        case recording(since: Date)
        /// A finished take in a temporary file, waiting to be saved or discarded.
        case recorded(URL, duration: TimeInterval)
    }

    @Published private(set) var devices: [Source] = []
    @Published private(set) var apps: [Source] = []
    @Published private(set) var state: State = .idle
    @Published private(set) var error: String?
    @Published var selectionID: String? {
        didSet {
            guard selectionID != oldValue else { return }
            UserDefaults.standard.set(selectionID, forKey: Self.selectionKey)
            restartCapture()
        }
    }
    /// Gain in dB applied to both the monitor and the recording.
    @Published var gainDB: Double {
        didSet {
            UserDefaults.standard.set(gainDB, forKey: Self.gainKey)
            shared.setGain(Float(pow(10, gainDB / 20)))
        }
    }
    /// Play a mic source through the current output. Apps are already audible, so it doesn't apply.
    @Published var listen = false {
        didSet { updateMonitor() }
    }

    /// Fast-changing meter values, kept in their own object so only the meter views redraw.
    let meter = Meter()

    static let gainRange: ClosedRange<Double> = -20...20
    private static let selectionKey = "quickRecordSource"
    private static let gainKey = "quickRecordGainDB"

    /// The Drum Set section's kit, recorded straight from its own audio engine.
    let drumSource = Source(kind: .drums, name: "Drum Set", symbol: "drum")
    /// The Piano section, recorded the same way.
    let pianoSource = Source(kind: .piano, name: "Piano", symbol: "pianokeys")
    var instrumentSources: [Source] { [drumSource, pianoSource] }

    var selection: Source? { (devices + instrumentSources + apps).first { $0.id == selectionID } }
    var isRecording: Bool { if case .recording = state { return true } else { return false } }

    // MARK: Visibility

    /// The Quick Record section is expanded (set by its view).
    var sectionShown = false {
        didSet {
            guard sectionShown != oldValue else { return }
            if !sectionShown { lastSaved = nil }
            updateCapture()
        }
    }
    private var panelVisible = false {
        didSet {
            guard panelVisible != oldValue else { return }
            // The "Saved to …" note is for right after saving; it goes once the panel closes.
            if !panelVisible { lastSaved = nil }
            updateCapture()
        }
    }

    private init() {
        selectionID = UserDefaults.standard.string(forKey: Self.selectionKey)
        gainDB = UserDefaults.standard.object(forKey: Self.gainKey) as? Double ?? 0
        shared.setGain(Float(pow(10, gainDB / 20)))
        refreshSources()

        // The panel being on screen, not key: opening a menu in it (the source picker) takes key
        // status away, and the monitor shouldn't restart for that.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                               object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow, PanelCoordinator.isMenuBarPanel(window) else { return }
            self?.panelVisible = window.isVisible && window.occlusionState.contains(.visible)
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshSources() }
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var devicesAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                        mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(system, &devicesAddress, .main) { [weak self] _, _ in self?.refreshSources() }
    }

    /// Input devices (ours and other apps' private aggregates left out), then apps that have
    /// opened audio, alphabetically.
    func refreshSources() {
        devices = AudioDevices.all()
            .filter { $0.inputStreams > 0 && !$0.uid.hasPrefix(CAProcess.ownAggregatePrefix) && !$0.uid.hasPrefix(Self.aggregatePrefix) }
            .map { Source(kind: .device(uid: $0.uid), name: $0.name, symbol: $0.symbol) }

        let own = ProcessInfo.processInfo.processIdentifier
        var withAudio: Set<String> = []
        for process in CAProcess.all() {
            let pid = CAProcess.pid(process)
            guard pid > 0, pid != own, let owner = CAProcess.owningAppBundleID(pid: pid, process: process) else { continue }
            withAudio.insert(owner)
        }
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
            .compactMap { app -> Source? in
                guard let id = app.bundleIdentifier, withAudio.contains(id) else { return nil }
                return Source(kind: .app(bundleID: id), name: app.localizedName ?? id, symbol: "app")
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        if selectionID == nil { selectionID = AudioDevices.defaultInputUID().map { "device:" + $0 } }
    }

    /// The app's icon, or for a device a grey app-icon-sized tile with its symbol, so both kinds
    /// line up at the same size.
    func icon(for source: Source) -> NSImage {
        if case .app(let bundleID) = source.kind,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        if case .drums = source.kind { return Self.drumTile }
        return Self.symbolTile(source.symbol)
    }

    static func symbolTile(_ symbol: String) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            // Inset like an app icon's own margin, so the tile isn't larger than icons beside it.
            let tile = rect.insetBy(dx: 2.5, dy: 2.5)
            let path = NSBezierPath(roundedRect: tile, xRadius: 6.5, yRadius: 6.5)
            NSGradient(starting: NSColor(white: 0.62, alpha: 1), ending: NSColor(white: 0.42, alpha: 1))?
                .draw(in: path, angle: -90)
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let s = image.size
                image.draw(in: NSRect(x: tile.midX - s.width / 2, y: tile.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
    }

    /// The same grey tile, with the Drum Set section's drum drawn on it.
    static let drumTile: NSImage = NSImage(size: NSSize(width: 32, height: 32), flipped: true) { rect in
        let tile = rect.insetBy(dx: 2.5, dy: 2.5)
        let path = NSBezierPath(roundedRect: tile, xRadius: 6.5, yRadius: 6.5)
        NSGradient(starting: NSColor(white: 0.62, alpha: 1), ending: NSColor(white: 0.42, alpha: 1))?
            .draw(in: path, angle: 90)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
        let glyph = DrumGlyph().path(in: CGRect(x: tile.midX - 8.5, y: tile.midY - 8, width: 17, height: 16))
        ctx.addPath(glyph.cgPath)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.7)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        return true
    }

    // MARK: Recording

    func startRecording() {
        guard !isRecording else { return }
        discard()
        lastSaved = nil
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ControlDeck Recording \(UUID().uuidString).m4a")
        shared.beginRecording(to: url)
        state = .recording(since: Date())
        meter.resetWaveform()
        updateCapture()
    }

    func stopRecording() {
        guard case .recording(let since) = state else { return }
        let url = shared.endRecording()
        let duration = Date().timeIntervalSince(since)
        if let url, (try? url.checkResourceIsReachable()) == true {
            state = .recorded(url, duration: duration)
        } else {
            state = .idle
            let name = selection?.name ?? "the source"
            error = shared.writeError
                ?? error   // a capture error from starting the take explains it best
                ?? (shared.buffersSeen == 0 ? "No audio arrived from \(name)."
                                            : "The recording couldn't be written.")
            NSLog("ControlDeck: Quick Record failed: buffers=\(shared.buffersSeen) written=\(shared.buffersWritten) "
                  + "capture=\(capture != nil) error=\(error ?? "-")")
        }
        updateCapture()
    }

    // MARK: Destination and saving

    /// Folder takes are saved into; Downloads until changed.
    @Published private(set) var destination: URL = QuickRecorder.savedDestination() {
        didSet { UserDefaults.standard.set(destination.path, forKey: Self.destinationKey) }
    }
    /// The last saved take, for "Show in Finder"; cleared when a new take starts.
    @Published private(set) var lastSaved: URL?

    private static let destinationKey = "quickRecordDestination"

    static let standardDestinations: [URL] = [
        FileManager.SearchPathDirectory.downloadsDirectory, .desktopDirectory, .documentDirectory, .musicDirectory,
    ].compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }

    private static func savedDestination() -> URL {
        if let path = UserDefaults.standard.string(forKey: destinationKey) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return standardDestinations.first ?? FileManager.default.homeDirectoryForCurrentUser
    }

    func setDestination(_ url: URL) { destination = url }

    /// Picks any folder with an Open panel.
    func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = destination
        panel.prompt = "Choose"
        panel.message = "Choose where Quick Record saves recordings"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.destination = url
        }
    }

    /// Moves the finished take into the destination folder under a dated, unused name.
    func save() {
        guard case .recorded(let temp, _) = state else { return }
        stopPlayback()
        let base = Self.defaultName()
        var target = destination.appendingPathComponent(base + ".m4a")
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = destination.appendingPathComponent("\(base) \(n).m4a")
            n += 1
        }
        do {
            try FileManager.default.moveItem(at: temp, to: target)
            state = .idle
            lastSaved = target
            meter.resetWaveform()
        } catch {
            self.error = "Couldn't save to \(destination.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func revealLastSaved() {
        if let lastSaved { NSWorkspace.shared.activateFileViewerSelecting([lastSaved]) }
    }

    // MARK: Playback of the pending take

    @Published private(set) var isPlaying = false
    private var player: AVAudioPlayer?
    private let playbackDelegate = PlaybackDelegate()

    func togglePlayback() {
        if isPlaying { stopPlayback(); return }
        guard case .recorded(let url, _) = state else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            playbackDelegate.onFinish = { [weak self] in self?.stopPlayback() }
            player.delegate = playbackDelegate
            // Resume from where the overview says (a click on it before pressing play).
            if meter.progress > 0, meter.progress < 0.999 { player.currentTime = meter.progress * player.duration }
            player.play()
            self.player = player
            isPlaying = true
            progressTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                guard let self, let player = self.player, player.duration > 0 else { return }
                self.meter.progress = player.currentTime / player.duration
            }
        } catch {
            self.error = "Couldn't play the recording: \(error.localizedDescription)"
        }
    }

    func stopPlayback() {
        progressTimer?.invalidate()
        progressTimer = nil
        let finished = player.map { !$0.isPlaying && $0.currentTime == 0 } ?? false
        player?.stop()
        player = nil
        if isPlaying { isPlaying = false }
        // Played to the end: back to the start for next time.
        if finished || meter.progress > 0.995 { meter.progress = 0 }
    }

    /// Jump to a point in the take (0…1), playing or not.
    func seek(to fraction: Double) {
        meter.progress = fraction
        if let player { player.currentTime = fraction * player.duration }
    }

    private var progressTimer: Timer?

    func discard() {
        stopPlayback()
        if case .recorded(let url, _) = state { try? FileManager.default.removeItem(at: url) }
        if !isRecording { state = .idle }
        error = nil
    }

    private static func defaultName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Recording \(f.string(from: Date()))"
    }

    // MARK: Capture

    /// State shared with the audio threads.
    private let shared = CaptureShared()
    private var capture: AudioCapture?
    private var monitor: MonitorOutput?
    private var meterTimer: Timer?
    private var runningSourceID: String?

    private func updateCapture() {
        let wanted = isRecording || (panelVisible && sectionShown)
        if wanted, let selection {
            if runningSourceID != selection.id { startCapture(selection) }
        } else {
            stopCapture()
        }
    }

    private func restartCapture() {
        // Switching source mid-take would splice two sources into one file; finish the take first.
        if isRecording { stopRecording() }
        stopCapture()
        updateCapture()
    }

    private func startCapture(_ source: Source) {
        NSLog("ControlDeck: Quick Record capturing \(source.id)")
        stopCapture()
        error = nil
        do {
            switch source.kind {
            case .device(let uid):
                guard micAccessGranted() else { return }
                guard let device = AudioDevices.all().first(where: { $0.uid == uid }) else {
                    error = "That input isn't connected."
                    return
                }
                capture = try IOCapture(device: device.id, shared: shared)
            case .app(let bundleID):
                capture = try IOCapture(app: bundleID, name: source.name, shared: shared)
            case .drums:
                capture = try SynthCapture(shared: shared,
                                           start: DrumSynth.shared.startCapture, stop: DrumSynth.shared.stopCapture)
            case .piano:
                capture = try SynthCapture(shared: shared,
                                           start: PianoSynth.shared.startCapture, stop: PianoSynth.shared.stopCapture)
            }
        } catch {
            self.error = "Couldn't start \(source.name): \(error.localizedDescription)"
            NSLog("ControlDeck: Quick Record capture failed: \(error)")
            return
        }
        runningSourceID = source.id
        updateMonitor()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.meter.push(peaks: self.shared.takePeaks(), recording: self.isRecording)
        }
    }

    private func stopCapture() {
        meterTimer?.invalidate()
        meterTimer = nil
        capture?.stop()
        capture = nil
        runningSourceID = nil
        updateMonitor()
        meter.push(peaks: [], recording: false)
    }

    /// True when the mic may be used now; otherwise asks (and retries once answered) or explains.
    private func micAccessGranted() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { [weak self] in
                    guard granted, let self else { return }
                    self.runningSourceID = nil
                    self.updateCapture()
                }
            }
        default:
            error = "Microphone access is off for ControlDeck in System Settings → Privacy & Security."
        }
        return false
    }

    /// Listen plays a device source through the default output, while it's being captured.
    private func updateMonitor() {
        let wanted = listen && capture != nil && selection?.isDevice == true
        if wanted, monitor == nil {
            monitor = MonitorOutput()
            shared.setMonitor(monitor)
        } else if !wanted, let monitor {
            shared.setMonitor(nil)
            monitor.stop()
            self.monitor = nil
        }
    }

    fileprivate static let aggregatePrefix = "io.paulmercur.ControlDeck.record."
}

// MARK: - Meter

extension QuickRecorder {
    /// Level and scrolling waveform for the panel, updated 30 times a second while capturing.
    final class Meter: ObservableObject {
        /// Per channel (one for mono, two for stereo): 0…1 on a −48…0 dBFS scale, with a
        /// meter-style fall-off.
        @Published private(set) var levels: [Double] = []
        /// Peak-hold position per channel, held for a moment, then falling.
        @Published private(set) var holds: [Double] = []
        /// Recent peaks (0…1), oldest first; grows while recording, then holds the take's tail.
        @Published private(set) var waveform: [Double] = []
        static let waveformLength = 90
        /// Every peak of the current take (30 a second), for the overview once it's recorded.
        private(set) var take: [Double] = []
        /// How far playback of the take has got, 0…1.
        @Published fileprivate(set) var progress: Double = 0
        private var holdAge: [Int] = []

        fileprivate func push(peaks: [Float], recording: Bool) {
            if peaks.count != levels.count {
                levels = Array(repeating: 0, count: peaks.count)
                holds = levels
                holdAge = Array(repeating: 0, count: peaks.count)
            }
            var nextLevels = levels, nextHolds = holds
            for (c, peak) in peaks.enumerated() {
                let db = 20 * log10(Double(max(peak, 1e-6)))
                let target = max(0, min(1, (db + 48) / 48))
                nextLevels[c] = target > levels[c] ? target : levels[c] * 0.8 + target * 0.2
                if nextLevels[c] >= holds[c] {
                    nextHolds[c] = nextLevels[c]
                    holdAge[c] = 0
                } else {
                    holdAge[c] += 1
                    // Hold about a second (30 ticks), then drop steadily.
                    if holdAge[c] > 30 { nextHolds[c] = max(nextLevels[c], holds[c] - 0.02) }
                }
            }
            if nextLevels != levels { levels = nextLevels }
            if nextHolds != holds { holds = nextHolds }
            if recording {
                take.append(Double(min(peaks.max() ?? 0, 1)))
                waveform.append(Double(min(peaks.max() ?? 0, 1)))
                if waveform.count > Self.waveformLength { waveform.removeFirst(waveform.count - Self.waveformLength) }
            }
        }

        fileprivate func resetWaveform() {
            waveform = []
            take = []
            progress = 0
        }
    }
}

// MARK: - Shared between the audio threads and the main thread

/// Gain, the peak since the meter last read it, and the file being written. Audio threads call
/// `process`; writing is moved off them onto a serial queue. The file has its own lock, so a
/// slow AAC encode never holds up the audio thread.
private final class CaptureShared {
    /// Guards gain, peaks, monitor, `recording` and `buffersSeen`: what `process` touches.
    private let lock = NSLock()
    private var gain: Float = 1
    /// Peak per channel since the meter last read it (one entry for mono, two for stereo).
    private var peaks: [Float] = []
    private var recording = false
    private var monitor: MonitorOutput?
    /// The output format of the last buffer, reused while the source's format stays the same.
    private var format: AVAudioFormat?

    /// Guards the file, its URL, the error and `buffersWritten`: what the write queue touches.
    private let fileLock = NSLock()
    private var file: AVAudioFile?
    private var fileURL: URL?
    private var _writeError: String?
    private var _buffersWritten = 0
    private var _buffersSeen = 0
    private let writeQueue = DispatchQueue(label: "ControlDeck.record.write", qos: .userInitiated)

    var writeError: String? { fileLock.withLock { _writeError } }
    /// Buffers that reached `process` / the file since the take began (for diagnosing a failed take).
    var buffersSeen: Int { lock.withLock { _buffersSeen } }
    var buffersWritten: Int { fileLock.withLock { _buffersWritten } }

    func setGain(_ g: Float) { lock.withLock { gain = g } }
    func setMonitor(_ m: MonitorOutput?) { lock.withLock { monitor = m } }

    func takePeaks() -> [Float] {
        lock.withLock {
            defer { for i in peaks.indices { peaks[i] = 0 } }
            return peaks
        }
    }

    func beginRecording(to url: URL) {
        fileLock.withLock {
            _buffersWritten = 0
            fileURL = url
            file = nil          // created from the first buffer, once its format is known
            _writeError = nil
        }
        lock.withLock {
            _buffersSeen = 0
            recording = true
        }
    }

    /// Finishes the file and returns where it is.
    func endRecording() -> URL? {
        lock.withLock { recording = false }
        // Let queued writes finish (the take's last moments), then close the file
        // (AVAudioFile closes on release).
        return writeQueue.sync {
            fileLock.withLock {
                defer { file = nil; fileURL = nil }
                return fileURL
            }
        }
    }

    /// Applies gain and folds to at most two channels (into a fresh buffer, so the source's own
    /// buffer can go back to it), meters it, and queues it for the file when recording.
    func process(_ input: AVAudioPCMBuffer) {
        guard let src = input.floatChannelData else { return }
        let channels = min(Int(input.format.channelCount), 2)
        let frames = Int(input.frameLength)
        guard channels > 0, frames > 0 else { return }
        let (g, cached) = lock.withLock { (gain, self.format) }
        let outFormat: AVAudioFormat
        if let cached, cached.sampleRate == input.format.sampleRate, Int(cached.channelCount) == channels {
            outFormat = cached
        } else {
            guard let made = AVAudioFormat(standardFormatWithSampleRate: input.format.sampleRate,
                                           channels: AVAudioChannelCount(channels)) else { return }
            outFormat = made
            lock.withLock { self.format = made }
        }
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(frames)),
              let dst = out.floatChannelData else { return }
        out.frameLength = AVAudioFrameCount(frames)
        var p: [Float] = Array(repeating: 0, count: channels)
        for c in 0..<channels {
            let s = src[c], d = dst[c]
            var m: Float = 0
            for i in 0..<frames {
                let v = s[i] * g
                d[i] = v
                m = max(m, abs(v))
            }
            p[c] = m
        }
        let (isRecording, monitor): (Bool, MonitorOutput?) = lock.withLock {
            if self.recording { _buffersSeen += 1 }
            if peaks.count != channels { peaks = p } else { for c in 0..<channels { peaks[c] = max(peaks[c], p[c]) } }
            return (self.recording, self.monitor)
        }
        monitor?.play(out)
        guard isRecording else { return }
        writeQueue.async { [weak self] in self?.write(out) }
    }

    private func write(_ buffer: AVAudioPCMBuffer) {
        fileLock.lock()
        defer { fileLock.unlock() }
        guard let url = fileURL else { return }
        if file == nil {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: buffer.format.sampleRate,
                AVNumberOfChannelsKey: buffer.format.channelCount,
                AVEncoderBitRateKey: buffer.format.channelCount == 1 ? 128_000 : 256_000,
            ]
            do {
                file = try AVAudioFile(forWriting: url, settings: settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            } catch {
                _writeError = "Couldn't create the file: \(error.localizedDescription)"
                fileURL = nil
                return
            }
        }
        do {
            try file?.write(from: buffer)
            _buffersWritten += 1
        } catch {
            _writeError = "Writing failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - Capture from a device or an app

/// Runs an IO proc on an input device, or on a private aggregate device holding a process tap of
/// an app (unmuted, so the app keeps playing normally), and hands each buffer to `CaptureShared`.
private protocol AudioCapture: AnyObject { func stop() }

/// Records the Drum Set or Piano: taps its engine's mix, which keeps running (silent between
/// notes) for as long as the tap is on, so pauses stay in the take.
private final class SynthCapture: AudioCapture {
    private let stopCapture: () -> Void

    init(shared: CaptureShared, start: (@escaping (AVAudioPCMBuffer) -> Void) throws -> Void,
         stop: @escaping () -> Void) throws {
        stopCapture = stop
        try start { [weak shared] buffer in shared?.process(buffer) }
    }

    func stop() { stopCapture() }
}

private final class IOCapture: AudioCapture {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    /// The device the IO proc runs on: the input itself, or the aggregate.
    private var ioDevice = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "ControlDeck.record.tap", qos: .userInteractive)

    /// An input device, read directly. (AVAudioEngine can't take a non-default input on macOS
    /// without also moving its output, and fails to start when they differ.)
    init(device: AudioDeviceID, shared: CaptureShared) throws {
        let streams = CAProcess.objectList(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        guard let first = streams.first else { throw RouteError(step: "Find the device's input", status: -1) }
        var address = AudioObjectPropertyAddress(mSelector: kAudioStreamPropertyVirtualFormat,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(first, &address, 0, nil, &size, &asbd)
        guard status == noErr, asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0, asbd.mBitsPerChannel == 32,
              let format = AVAudioFormat(streamDescription: &asbd) else {
            throw RouteError(step: "Read the input format", status: status)
        }
        try start(on: device, format: format, skip: 0, shared: shared)
    }

    init(app bundleID: String, name: String, shared: CaptureShared) throws {
        let own = ProcessInfo.processInfo.processIdentifier
        let processes = CAProcess.all().filter { process in
            let pid = CAProcess.pid(process)
            return pid > 0 && pid != own && CAProcess.owningAppBundleID(pid: pid, process: process) == bundleID
        }
        guard !processes.isEmpty else { throw RouteError(step: "\(name) hasn't opened audio yet; find", status: -1) }

        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        description.name = "ControlDeck Quick Record: \(name)"
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else {
            throw RouteError(step: "Create tap", status: -1)
        }
        tapID = tap

        // The tap's stream format (Float32, usually interleaved stereo).
        var formatAddress = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                                       mScope: kAudioObjectPropertyScopeGlobal,
                                                       mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &formatAddress, 0, nil, &size, &asbd) == noErr,
              let tapFormat = AVAudioFormat(streamDescription: &asbd) else {
            stop()
            throw RouteError(step: "Read tap format", status: -1)
        }

        // An aggregate needs a real device for its clock; the default output is always there.
        guard let outputUID = AudioDevices.defaultOutputUID() else {
            stop()
            throw RouteError(step: "Find an output device", status: -1)
        }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ControlDeck Quick Record",
            kAudioAggregateDeviceUIDKey: QuickRecorder.aggregatePrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg)
        guard status == noErr else {
            stop()
            throw RouteError(step: "Create aggregate device", status: status)
        }
        aggregateID = agg

        // Input buffers: the output device's own inputs (if any) come first, then the tap's.
        try start(on: agg, format: tapFormat, skip: CAProcess.inputStreamCount(uid: outputUID), shared: shared)
    }

    /// Starts an IO proc on `device` whose input buffers from index `skip` carry `tapFormat`.
    private func start(on device: AudioObjectID, format tapFormat: AVAudioFormat, skip: Int,
                       shared: CaptureShared) throws {
        let tapBuffers = tapFormat.isInterleaved ? 1 : Int(tapFormat.channelCount)
        let block: AudioDeviceIOBlock = { _, inInput, _, _, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInput))
            guard inputs.count >= skip + tapBuffers else { return }
            // Wrap just the tap's buffers in a list of their own, without copying.
            let list = AudioBufferList.allocate(maximumBuffers: tapBuffers)
            defer { free(list.unsafeMutablePointer) }
            for i in 0..<tapBuffers { list[i] = inputs[skip + i] }
            guard let wrapped = AVAudioPCMBuffer(pcmFormat: tapFormat, bufferListNoCopy: list.unsafePointer) else { return }
            if tapFormat.isInterleaved {
                // `process` reads per-channel arrays; split interleaved samples out first.
                guard let split = IOCapture.deinterleave(wrapped) else { return }
                shared.process(split)
            } else {
                shared.process(wrapped)
            }
        }
        do {
            var proc: AudioDeviceIOProcID?
            let s1 = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue, block)
            guard s1 == noErr, let proc else { throw RouteError(step: "Create IO proc", status: s1) }
            procID = proc
            ioDevice = device
            let s2 = AudioDeviceStart(device, proc)
            guard s2 == noErr else { throw RouteError(step: "Start device", status: s2) }
        } catch {
            stop()
            throw error
        }
    }

    private static func deinterleave(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let channels = Int(buffer.format.channelCount), frames = Int(buffer.frameLength)
        guard let src = buffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float32.self),
              let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate,
                                         channels: AVAudioChannelCount(channels)),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let dst = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(frames)
        for c in 0..<channels {
            for i in 0..<frames { dst[c][i] = src[i * channels + c] }
        }
        return out
    }

    func stop() {
        if let procID, ioDevice != kAudioObjectUnknown {
            AudioDeviceStop(ioDevice, procID)
            AudioDeviceDestroyIOProcID(ioDevice, procID)
        }
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        ioDevice = kAudioObjectUnknown
        aggregateID = kAudioObjectUnknown
        tapID = kAudioObjectUnknown
    }

    deinit { stop() }
}

// MARK: - Listen

/// Plays captured buffers through the default output with an output-only engine. Buffers arrive
/// from the capture thread; if the output falls behind, the oldest audio is dropped so the
/// monitor stays close to live instead of drifting later and later.
private final class MonitorOutput {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private let lock = NSLock()
    private var queued = 0
    private static let maxQueued = 4

    init() { engine.attach(player) }

    /// Called only from the capture thread, one buffer at a time.
    func play(_ buffer: AVAudioPCMBuffer) {
        if format != buffer.format {
            // First buffer, or the source's format changed: (re)wire for it.
            player.stop()
            engine.stop()
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            format = buffer.format
            lock.withLock { queued = 0 }
            do { try engine.start() } catch {
                NSLog("ControlDeck: Quick Record monitor failed: \(error)")
                return
            }
            player.play()
        }
        guard engine.isRunning else { return }
        // The lock only guards the count: AVAudioPlayerNode may run completions synchronously
        // from stop(), which must not find it held.
        let full: Bool = lock.withLock {
            if queued >= Self.maxQueued { return true }
            queued += 1
            return false
        }
        guard !full else { return }
        player.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.queued = max(0, self.queued - 1) }
        }
    }

    func stop() {
        player.stop()
        engine.stop()
    }
}

/// AVAudioPlayer's delegate must be an NSObject; this forwards "finished" to the recorder.
private final class PlaybackDelegate: NSObject, AVAudioPlayerDelegate {
    var onFinish: (() -> Void)?
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { self.onFinish?() }
    }
}
