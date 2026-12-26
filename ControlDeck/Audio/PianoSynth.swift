import AVFoundation

/// Sound for the Piano section. When Logic Pro is installed, notes come from its Steinway Grand:
/// the instrument (.exs) is read at runtime to find each sampled note in Logic's own sample file
/// (never copied into this app), and notes between samples are re-pitched from the nearest one.
/// Without Logic, macOS's built-in General MIDI piano plays instead. The audio engine starts on
/// the first note and stops after a few idle seconds.
final class PianoSynth {
    static let shared = PianoSynth()

    private let engine = AVAudioEngine()
    /// Logic samples: a pool of voices, so held and ringing notes overlap.
    private var voices: [AVAudioPlayerNode] = []
    private var voiceNotes: [UInt8?] = []
    private var voiceStarted: [Date] = []
    private var buffers: [UInt8: AVAudioPCMBuffer] = [:]
    /// Built-in fallback.
    private var sampler: AVAudioUnitSampler?
    private var steinway: SteinwaySamples?
    private var isLoaded = false
    private var idleTimer: Timer?
    private var isCapturing = false
    private var fadeTimers: [Int: Timer] = [:]

    /// Enough for a few pedalled chords before the oldest note is cut.
    private static let voiceCount = 24

    /// The sustain pedal: while it's down, released notes keep ringing until it comes up.
    var sustain = false {
        didSet {
            guard !sustain, oldValue else { return }
            for note in sustained { release(note) }
            sustained = []
        }
    }
    /// Notes let go while the pedal is down.
    private var sustained: Set<UInt8> = []

    private init() {
        engine.mainMixerNode.outputVolume = 0.9
    }

    /// Whether Logic's Steinway is used rather than the built-in piano.
    static var hasRecordedPiano: Bool { SteinwaySamples.isAvailable }

    // MARK: Playing

    func noteOn(_ note: UInt8) {
        loadIfNeeded()
        guard startEngine() else { return }
        idleTimer?.invalidate()
        // Striking a note the pedal is holding damps its earlier ring, so repeats don't pile up.
        if sustained.remove(note) != nil { release(note) }
        idleTimer?.invalidate()
        if let sampler {
            sampler.startNote(note, withVelocity: 96, onChannel: 0)
            return
        }
        guard let buffer = buffer(for: note) else { return }
        // A free voice, or else the one that started longest ago.
        let index = voiceNotes.firstIndex(where: { $0 == nil }) ?? voiceStarted.indices.min { voiceStarted[$0] < voiceStarted[$1] } ?? 0
        fadeTimers[index]?.invalidate()
        fadeTimers[index] = nil
        let voice = voices[index]
        let started = Date()
        voiceNotes[index] = note
        voiceStarted[index] = started
        voice.volume = 1
        voice.scheduleBuffer(buffer, at: nil, options: .interrupts) { [weak self] in
            // Free the voice once its note has rung out (unless a newer note took it since).
            DispatchQueue.main.async {
                guard let self, self.voiceStarted[index] == started else { return }
                self.voiceNotes[index] = nil
            }
        }
        if !voice.isPlaying { voice.play() }
    }

    /// Lets a note go, or leaves it ringing while the sustain pedal is down.
    func noteOff(_ note: UInt8) {
        if sustain { sustained.insert(note) } else { release(note) }
    }

    /// Releases a note: it fades out quickly, like a key let up with the damper falling.
    private func release(_ note: UInt8) {
        if let sampler {
            sampler.stopNote(note, onChannel: 0)
            scheduleIdleStop()
            return
        }
        for index in voiceNotes.indices where voiceNotes[index] == note && fadeTimers[index] == nil {
            let voice = voices[index]
            let start = Date()
            fadeTimers[index] = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
                let t = Date().timeIntervalSince(start) / 0.35
                voice.volume = Float(max(0, 1 - t) * max(0, 1 - t))
                guard t >= 1 else { return }
                timer.invalidate()
                voice.stop()
                self?.fadeTimers[index] = nil
                self?.voiceNotes[index] = nil
            }
        }
        scheduleIdleStop()
    }

    // MARK: Engine

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        if let samples = SteinwaySamples() {
            steinway = samples
            let format = AVAudioFormat(standardFormatWithSampleRate: samples.sampleRate, channels: 2)
            for _ in 0..<Self.voiceCount {
                let voice = AVAudioPlayerNode()
                engine.attach(voice)
                engine.connect(voice, to: engine.mainMixerNode, format: format)
                voices.append(voice)
            }
            voiceNotes = Array(repeating: nil, count: Self.voiceCount)
            voiceStarted = Array(repeating: .distantPast, count: Self.voiceCount)
        } else {
            let sampler = AVAudioUnitSampler()
            engine.attach(sampler)
            engine.connect(sampler, to: engine.mainMixerNode, format: nil)
            let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
            try? sampler.loadSoundBankInstrument(at: bank, program: 0,
                                                 bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
            self.sampler = sampler
        }
    }

    private var preloading: Set<UInt8> = []

    /// Prepares `notes` on a background queue, so their first press plays straight away.
    func preload(_ notes: ClosedRange<UInt8>) {
        loadIfNeeded()
        guard let steinway else { return }
        let missing = notes.filter { buffers[$0] == nil && !preloading.contains($0) }
        guard !missing.isEmpty else { return }
        preloading.formUnion(missing)
        DispatchQueue.global(qos: .userInitiated).async {
            let made = missing.compactMap { note in steinway.buffer(for: note).map { (note, $0) } }
            DispatchQueue.main.async {
                for (note, buffer) in made where self.buffers[note] == nil { self.buffers[note] = buffer }
                self.preloading.subtract(missing)
            }
        }
    }

    private func buffer(for note: UInt8) -> AVAudioPCMBuffer? {
        if let cached = buffers[note] { return cached }
        let made = steinway?.buffer(for: note)
        buffers[note] = made
        return made
    }

    private func startEngine() -> Bool {
        if engine.isRunning { return true }
        engine.prepare()
        return (try? engine.start()) != nil
    }

    private func scheduleIdleStop() {
        idleTimer?.invalidate()
        guard !isCapturing else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            guard let self, !self.isCapturing else { return }
            self.voices.forEach { $0.stop() }
            self.voiceNotes = self.voiceNotes.map { _ in nil }
            self.engine.stop()
        }
    }

    // MARK: Quick Record

    /// Starts the engine and hands every buffer of the piano's mix to `handler` (on an audio
    /// thread) until `stopCapture`.
    func startCapture(_ handler: @escaping (AVAudioPCMBuffer) -> Void) throws {
        loadIfNeeded()
        idleTimer?.invalidate()
        idleTimer = nil
        let mixer = engine.mainMixerNode
        mixer.removeTap(onBus: 0)
        mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in handler(buffer) }
        isCapturing = true
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    func stopCapture() {
        guard isCapturing else { return }
        engine.mainMixerNode.removeTap(onBus: 0)
        isCapturing = false
        scheduleIdleStop()
    }
}

// MARK: - Logic's Steinway Grand

/// Reads Logic's "Steinway Grand Piano 2" instrument (.exs) for where each sampled note sits in
/// its consolidated sample file. Logic samples every third note; the rest are re-pitched.
private struct SteinwaySamples {
    static let instrument = URL(fileURLWithPath: "/Library/Application Support/Logic/Sampler Instruments/"
                                + "01 Acoustic Pianos/Steinway Grand Piano 2.exs")
    static let samples = URL(fileURLWithPath: "/Library/Application Support/Logic/EXS Factory Samples/"
                             + "01 Acoustic Pianos/Steinway Piano_consolidated.caf")

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: instrument.path) && FileManager.default.fileExists(atPath: samples.path)
    }

    /// One region of the sample file per sampled note: a middle layer of its several.
    private let regions: [UInt8: Range<Int>]
    let sampleRate: Double

    init?() {
        guard Self.isAvailable, let data = try? Data(contentsOf: Self.instrument),
              let file = try? AVAudioFile(forReading: Self.samples) else { return nil }
        sampleRate = file.processingFormat.sampleRate
        var byNote: [UInt8: [Range<Int>]] = [:]
        let bytes = [UInt8](data)
        func u32(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o+1]) << 8 | Int(bytes[o+2]) << 16 | Int(bytes[o+3]) << 24 }
        var p = 0
        // Same chunk layout as the drum kit's .exs (see SoCalKit in DrumSynth).
        while p + 84 <= bytes.count {
            let kind = bytes[p + 3] & 0x0F
            let size = u32(p + 4)
            guard size >= 0, p + 84 + size <= bytes.count else { break }
            if kind == 1, p + 104 <= bytes.count {
                let start = u32(p + 96), end = u32(p + 100)
                if end > start { byNote[bytes[p + 85], default: []].append(start..<end) }
            }
            p += 84 + size
        }
        regions = byNote.mapValues { $0[$0.count / 2] }
        guard !regions.isEmpty else { return nil }
    }

    /// The note from its nearest sample, re-pitched by resampling.
    func buffer(for note: UInt8) -> AVAudioPCMBuffer? {
        guard let root = regions.keys.min(by: { abs(Int($0) - Int(note)) < abs(Int($1) - Int(note)) }),
              let region = regions[root],
              let file = try? AVAudioFile(forReading: Self.samples),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(region.count))
        else { return nil }
        file.framePosition = AVAudioFramePosition(region.lowerBound)
        guard (try? file.read(into: source, frameCount: AVAudioFrameCount(region.count))) != nil else { return nil }
        let shift = Int(note) - Int(root)
        let out = shift == 0 ? source : Self.repitch(source, semitones: shift) ?? source
        Self.fadeTail(out)
        return out
    }

    /// Plays `buffer` faster or slower, as a sampler does: reading it as if recorded at a higher or
    /// lower rate and converting back to the real rate.
    private static func repitch(_ buffer: AVAudioPCMBuffer, semitones: Int) -> AVAudioPCMBuffer? {
        let ratio = pow(2, Double(semitones) / 12)
        let rate = buffer.format.sampleRate
        guard let channels = buffer.floatChannelData,
              let asIf = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate * ratio,
                                       channels: buffer.format.channelCount, interleaved: false),
              let relabelled = AVAudioPCMBuffer(pcmFormat: asIf, frameCapacity: buffer.frameLength),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                         channels: buffer.format.channelCount, interleaved: false),
              let converter = AVAudioConverter(from: asIf, to: target),
              let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) / ratio) + 1024)
        else { return nil }
        relabelled.frameLength = buffer.frameLength
        for c in 0..<Int(buffer.format.channelCount) {
            relabelled.floatChannelData![c].update(from: channels[c], count: Int(buffer.frameLength))
        }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return relabelled
        }
        return error == nil ? out : nil
    }

    /// A short fade at the end, so a sample that's cut off doesn't click.
    private static func fadeTail(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength), fade = min(frames, Int(buffer.format.sampleRate * 0.3))
        for c in 0..<Int(buffer.format.channelCount) {
            for i in 0..<fade { channels[c][frames - fade + i] *= Float(fade - i) / Float(fade) }
        }
    }
}
