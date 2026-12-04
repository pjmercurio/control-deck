import AVFoundation
import CoreAudio

/// Live level of the current system input, for the Mic fader's overlay line.
/// Captures the default input with AVAudioEngine only while `isActive` (panel open + feature on);
/// macOS shows its orange mic-in-use indicator during that time.
final class InputLevelMeter: ObservableObject {
    @Published private(set) var level: Double = 0   // 0…1 on a −60…0 dBFS scale

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            isActive ? start() : stop()
        }
    }

    private var engine: AVAudioEngine?
    private var timer: Timer?
    private var configObserver: NSObjectProtocol?
    private let peakRMS = UnsafeMutablePointer<Float>.allocate(capacity: 1)

    init() { peakRMS.initialize(to: 0) }

    deinit {
        stop()
        peakRMS.deallocate()
    }

    /// Re-evaluate after the system input changes (e.g. switching from AirPods to the built-in mic).
    func inputDidChange() {
        guard isActive else { return }
        stop()
        start()
    }

    /// Recording from a Bluetooth mic forces headphones into headset (HFP) mode, and macOS then
    /// pulls the *output* back to them too — so the meter must never open a Bluetooth input.
    static func defaultInputIsBluetooth() -> Bool {
        let id = AudioController.get(AudioObjectID(kAudioObjectSystemObject),
                                     AudioController.addr(kAudioHardwarePropertyDefaultInputDevice),
                                     AudioDeviceID(kAudioObjectUnknown)) ?? kAudioObjectUnknown
        guard id != kAudioObjectUnknown else { return false }
        let transport = AudioController.get(id, AudioController.addr(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
        return transport == UInt32(kAudioDeviceTransportTypeBluetooth)
            || transport == UInt32(kAudioDeviceTransportTypeBluetoothLE)
    }

    private func start() {
        guard !Self.defaultInputIsBluetooth() else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { [weak self] in
                    if granted, let self, self.isActive { self.start() }
                }
            }
            return
        default:
            return   // denied: no overlay
        }
        guard engine == nil else { return }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }

        let peakRMS = self.peakRMS
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { return }
            var sum: Float = 0
            let samples = data[0]
            for i in 0..<frames { sum += samples[i] * samples[i] }
            let rms = sqrtf(sum / Float(frames))
            if rms > peakRMS.pointee { peakRMS.pointee = rms }
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            NSLog("ControlDeck: input meter failed to start: \(error)")
            return
        }
        self.engine = engine

        // Default input changed (or device format changed): rebuild on the new device.
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: .main) { [weak self] _ in
            guard let self, self.isActive else { return }
            self.stop()
            self.start()
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            let rms = self.peakRMS.pointee
            self.peakRMS.pointee = 0
            let db = 20 * log10(Double(max(rms, 1e-6)))
            let target = max(0, min(1, (db + 60) / 60))
            // Instant attack, smooth release — reads like a hardware meter.
            let next = target > self.level ? target : self.level * 0.75 + target * 0.25
            if abs(next - self.level) > 0.005 { self.level = next }
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        peakRMS.pointee = 0
        if level != 0 { level = 0 }
    }
}
