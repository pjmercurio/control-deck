import AVFoundation

/// Sound for the Drum Set section: a rock kit. When Logic Pro is installed, each piece is one hard
/// hit from Drum Kit Designer's "SoCal" acoustic kit, read at runtime from Logic's own files (never
/// copied into this app). Logic keeps every hit of a drum in one long file and maps them in an .exs
/// instrument; `SoCalKit` reads that map to find each hit. Without Logic, recordings bundled with
/// the app play (the iPhone app's own kit), and failing those, pieces are synthesised.
/// The audio engine starts on the first hit and stops after a few idle seconds.
final class DrumSynth {
    static let shared = DrumSynth()

    enum Piece: String, CaseIterable, Identifiable {
        case kick, snare, crossStick, highTom, midTom, floorTom, hiHat, openHiHat, hiHatFoot, crash, splash, ride, rideBell
        var id: String { rawValue }

        var name: String {
            switch self {
            case .kick:     return "Kick"
            case .snare:    return "Snare"
            case .highTom:  return "High Tom"
            case .midTom:   return "Mid Tom"
            case .floorTom: return "Floor Tom"
            case .hiHat:    return "Hi-Hat"
            case .openHiHat: return "Open Hi-Hat"
            case .hiHatFoot: return "Hi-Hat Pedal"
            case .crossStick: return "Cross Stick"
            case .crash:    return "Crash"
            case .splash:   return "Splash"
            case .ride:     return "Ride"
            case .rideBell: return "Ride Bell"
            }
        }

        /// Which recorded hit to use: hard, short of the very hardest (often harsh) one. The ride
        /// is played lighter, where it has its clear "ping" instead of a crash-like wash.
        fileprivate var velocity: UInt8 { self == .ride ? 80 : 112 }

        /// The file of this piece in the app bundle (the iPhone app's own recorded kit, in
        /// ControlDeckDrums/Sounds), used when Logic's kit isn't there.
        fileprivate var bundledSample: String {
            switch self {
            case .kick:     return "Kick"
            case .snare:    return "Snare"
            case .highTom:  return "HighTom"
            case .midTom:   return "LowTom"
            case .floorTom: return "FloorTom"
            case .hiHat:    return "HiHat"
            case .openHiHat: return "OpenHiHat"
            case .hiHatFoot: return "HiHatFoot"
            case .crossStick: return "CrossStick"
            case .crash:    return "Crash"
            case .splash:   return "Splash"
            case .ride:     return "Ride"
            case .rideBell: return "RideBell"
            }
        }

        var isCymbal: Bool { [.hiHat, .openHiHat, .hiHatFoot, .crash, .splash, .ride, .rideBell].contains(self) }

        /// General MIDI note, which Drum Kit Designer follows.
        fileprivate var midiNote: UInt8 {
            switch self {
            case .kick:     return 36
            case .snare:    return 38
            case .highTom:  return 48
            case .midTom:   return 47
            case .floorTom: return 43
            case .hiHat:    return 42
            case .openHiHat: return 46
            case .hiHatFoot: return 44
            case .crossStick: return 37
            case .crash:    return 49
            case .splash:   return 55
            case .ride:     return 51
            case .rideBell: return 53
            }
        }
    }

    private let engine = AVAudioEngine()
    /// A few voices per piece, used in turn, so a new hit doesn't cut off the last one's ring.
    private var players: [Piece: [AVAudioPlayerNode]] = [:]
    private var nextVoice: [Piece: Int] = [:]
    private static let voicesPerPiece = 4
    private var buffers: [Piece: AVAudioPCMBuffer] = [:]
    private var isLoaded = false
    private var idleTimer: Timer?
    /// While Quick Record captures the kit, the engine stays on so its tap gets steady audio.
    private var isCapturing = false

    private init() {
        for piece in Piece.allCases {
            players[piece] = (0..<Self.voicesPerPiece).map { _ in
                let player = AVAudioPlayerNode()
                engine.attach(player)
                return player
            }
        }
        engine.mainMixerNode.outputVolume = 0.85
    }

    /// Whether the real (Logic) kit is used rather than synthesised sounds.
    static var hasRecordedKit: Bool { SoCalKit.isAvailable }

    /// Plays a piece. Earlier hits keep ringing; only the oldest of its voices is reused.
    func hit(_ piece: Piece) {
        loadIfNeeded()
        guard let buffer = buffers[piece], let voices = players[piece], !voices.isEmpty else { return }
        let index = nextVoice[piece, default: 0]
        nextVoice[piece] = (index + 1) % voices.count
        let player = voices[index]
        if !engine.isRunning {
            engine.prepare()
            guard (try? engine.start()) != nil else { return }
        }
        // Closing the hi-hat chokes an open one that's still ringing.
        if piece == .hiHat || piece == .hiHatFoot { players[.openHiHat]?.forEach { $0.stop() } }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
        scheduleIdleStop()
    }

    private var isPreloading = false

    /// Reads the kit's sounds in the background (call when the kit appears), so the first hit
    /// doesn't wait for Logic's files.
    func preload() {
        guard !isLoaded, !isPreloading else { return }
        isPreloading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let buffers = Self.readBuffers()
            DispatchQueue.main.async {
                self.isPreloading = false
                if !self.isLoaded { self.install(buffers) }
            }
        }
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        install(Self.readBuffers())
    }

    private static func readBuffers() -> [Piece: AVAudioPCMBuffer] {
        let recorded = SoCalKit.load(Piece.allCases.map { ($0.midiNote, $0.velocity) })
        var buffers: [Piece: AVAudioPCMBuffer] = [:]
        for piece in Piece.allCases {
            buffers[piece] = recorded[piece.midiNote] ?? bundled(piece) ?? synthesise(piece)
        }
        return buffers
    }

    private func install(_ loaded: [Piece: AVAudioPCMBuffer]) {
        for (piece, buffer) in loaded {
            buffers[piece] = buffer
            for player in players[piece] ?? [] {
                engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            }
        }
        isLoaded = true
    }

    /// Starts the engine and hands every buffer of the kit's mix to `handler` (on an audio thread)
    /// until `stopCapture`.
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

    private func scheduleIdleStop() {
        idleTimer?.invalidate()
        guard !isCapturing else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.players.values.joined().forEach { $0.stop() }
            self.engine.stop()
        }
    }

    // MARK: Bundled samples

    /// The piece's recording shipped in the app bundle, if there is one.
    private static func bundled(_ piece: Piece) -> AVAudioPCMBuffer? {
        guard let url = Bundle.main.url(forResource: piece.bundledSample, withExtension: "caf"),
              let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil else { return nil }
        return buffer
    }

    // MARK: Synthesised fallback

    private static func synthesise(_ piece: Piece) -> AVAudioPCMBuffer? {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let rate = format.sampleRate
        let duration: Double
        switch piece {
        case .kick:                 duration = 0.6
        case .snare:                duration = 0.3
        case .highTom, .midTom:     duration = 0.5
        case .floorTom:             duration = 0.7
        case .hiHat:                duration = 0.12
        case .openHiHat:            duration = 0.7
        case .hiHatFoot:            duration = 0.1
        case .crossStick:           duration = 0.12
        case .crash:                duration = 1.8
        case .splash:               duration = 1
        case .ride:                 duration = 2.2
        case .rideBell:             duration = 2
        }
        let frames = AVAudioFrameCount(duration * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let out = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames

        var noise = Noise()
        var phase = 0.0
        var previousNoise: Float = 0
        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            let n = noise.next()
            let bright = Double(n - previousNoise) * 0.5   // crude high-pass for wires and cymbals
            previousNoise = n
            var sample = 0.0
            switch piece {
            case .kick:
                phase += 2 * .pi * (45 + 110 * exp(-t * 28)) / rate
                sample = sin(phase) * exp(-t * 6.5) + Double(n) * 0.25 * exp(-t * 300)
            case .snare:
                phase += 2 * .pi * (185 + 40 * exp(-t * 40)) / rate
                sample = sin(phase) * 0.55 * exp(-t * 22) + bright * 0.9 * exp(-t * 14)
            case .highTom, .midTom, .floorTom:
                let (start, end): (Double, Double) = piece == .highTom ? (260, 190) : piece == .midTom ? (200, 145) : (140, 95)
                phase += 2 * .pi * (end + (start - end) * exp(-t * 9)) / rate
                sample = sin(phase) * exp(-t * (piece == .floorTom ? 5.5 : 7.5)) + Double(n) * 0.12 * exp(-t * 80)
            case .hiHat:
                sample = bright * exp(-t * 45) + metallic(t, base: 410) * 0.25 * exp(-t * 60)
            case .openHiHat:
                sample = bright * 0.8 * exp(-t * 6) + metallic(t, base: 410) * 0.25 * exp(-t * 9)
            case .hiHatFoot:
                // The two cymbals closing on each other: a short, dull "chick".
                sample = bright * 0.5 * exp(-t * 70) + metallic(t, base: 410) * 0.2 * exp(-t * 90)
            case .crossStick:
                // Stick across the rim: a woody click.
                phase += 2 * .pi * 1_700 / rate
                sample = sin(phase) * 0.6 * exp(-t * 70) + bright * 0.5 * exp(-t * 120)
            case .rideBell:
                sample = metallic(t, base: 760) * 0.55 * exp(-t * 1.6) + bright * 0.2 * exp(-t * 40)
            case .splash:
                sample = (bright * 0.9 + metallic(t, base: 520) * 0.2) * exp(-t * 5)
            case .crash:
                sample = (bright * 0.9 + metallic(t, base: 330) * 0.2) * exp(-t * 2.4)
            case .ride:
                // A defined "ping" over a quieter wash.
                sample = metallic(t, base: 560) * 0.45 * exp(-t * 2) + bright * 0.3 * exp(-t * 3.5)
                    + bright * 0.5 * exp(-t * 60)
            }
            let attack = min(1, t / 0.0015)   // avoids a click at the very start
            out[i] = Float(max(-1, min(1, sample * attack * 0.9)))
        }
        return buffer
    }

    /// Inharmonic square-ish partials, the classic recipe for a cymbal's metallic shimmer.
    private static func metallic(_ t: Double, base: Double) -> Double {
        let ratios = [1.0, 1.4471, 1.6170, 1.9265, 2.5028, 2.6637]
        return ratios.reduce(0) { $0 + (sin(2 * .pi * base * $1 * t) > 0 ? 1 : -1) } / Double(ratios.count)
    }

    /// Fast deterministic white noise (xorshift), so every hit sounds the same.
    private struct Noise {
        var state: UInt32 = 0x9E37_79B9
        mutating func next() -> Float {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            return Float(state) / Float(UInt32.max) * 2 - 1
        }
    }
}

// MARK: - Logic Drum Kit Designer "SoCal" kit

/// Reads Logic's SoCal Kit instrument (.exs) to find, for each MIDI note, one loud hit inside the
/// kit's consolidated sample files, and loads just that slice.
private enum SoCalKit {
    static let instrument = URL(fileURLWithPath: "/Library/Application Support/Logic/Sampler Instruments/"
                                + "03 Drums & Percussion/04 Drum Kit Designer/Drum Kit Designer/Stereo/SoCal Kit.exs")
    static let samples = URL(fileURLWithPath: "/Library/Application Support/Logic/EXS Factory Samples/"
                             + "Drum Kit Designer Consolidated/Drum Kit Designer/Stereo")

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: instrument.path) && FileManager.default.fileExists(atPath: samples.path)
    }

    private struct Zone {
        let note: UInt8
        let velocities: ClosedRange<UInt8>
        let start: Int
        let end: Int
        let sampleIndex: Int
    }

    static func load(_ notes: [(note: UInt8, velocity: UInt8)]) -> [UInt8: AVAudioPCMBuffer] {
        guard isAvailable, let data = try? Data(contentsOf: instrument) else { return [:] }
        let (zones, files) = parse(data)
        var result: [UInt8: AVAudioPCMBuffer] = [:]
        for (note, velocity) in notes {
            let candidates = zones.filter { $0.note == note && $0.end > $0.start && files.indices.contains($0.sampleIndex) }
            guard let zone = candidates.first(where: { $0.velocities.contains(velocity) })
                    ?? candidates.max(by: { $0.velocities.upperBound < $1.velocities.upperBound }),
                  let buffer = slice(samples.appendingPathComponent(files[zone.sampleIndex]),
                                     from: zone.start, to: zone.end) else { continue }
            result[note] = buffer
        }
        return result
    }

    /// EXS chunks: 4-byte type (high nibble of the top byte: 1 = zone, 3 = sample), 4-byte
    /// little-endian payload size, an 84-byte header (name at 20), then the payload.
    /// Zone fields: note at 85, velocity low/high at 93/94, sample start/end at 96/100, sample index at 176.
    private static func parse(_ d: Data) -> ([Zone], [String]) {
        var zones: [Zone] = [], files: [String] = []
        let bytes = [UInt8](d)
        func u32(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o+1]) << 8 | Int(bytes[o+2]) << 16 | Int(bytes[o+3]) << 24 }
        var p = 0
        while p + 84 <= bytes.count {
            let kind = (bytes[p + 3] >> 0) & 0x0F
            let size = u32(p + 4)
            guard size >= 0, p + 84 + size <= bytes.count else { break }
            if kind == 1, p + 180 <= bytes.count {
                let lo = bytes[p + 93], hi = bytes[p + 94]
                zones.append(Zone(note: bytes[p + 85], velocities: min(lo, hi)...max(lo, hi),
                                  start: u32(p + 96), end: u32(p + 100), sampleIndex: u32(p + 176)))
            } else if kind == 3 {
                let nameBytes = bytes[(p + 20)..<(p + 84)].prefix { $0 != 0 }
                files.append(String(decoding: nameBytes, as: UTF8.self))
            }
            p += 84 + size
        }
        return (zones, files)
    }

    /// Reads frames start..<end, with a short fade-out so a cut-off ring doesn't click.
    private static func slice(_ url: URL, from start: Int, to end: Int) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url), start < Int(file.length) else { return nil }
        let count = AVAudioFrameCount(min(end, Int(file.length)) - start)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { return nil }
        file.framePosition = AVAudioFramePosition(start)
        guard (try? file.read(into: buffer, frameCount: count)) != nil, let channels = buffer.floatChannelData else { return nil }
        let frames = Int(buffer.frameLength), fade = min(frames, Int(file.processingFormat.sampleRate * 0.05))
        for c in 0..<Int(buffer.format.channelCount) {
            for i in 0..<fade { channels[c][frames - fade + i] *= Float(fade - i) / Float(fade) }
        }
        return buffer
    }
}
