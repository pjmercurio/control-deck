import AVFoundation
import CoreAudio

/// Live levels for specific (non-default) inputs, keyed by Core Audio device UID.
/// One AVCaptureSession per device; levels come from the connection's audio channels
/// (averagePowerLevel, dBFS), polled at 15 Hz. Only runs for the UIDs passed to `setActive`.
final class DeviceLevelMeter: ObservableObject {
    @Published private(set) var levels: [String: Double] = [:]

    private final class Tap {
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        let sink = SampleSink()
        let queue = DispatchQueue(label: "ControlDeck.devicemeter")
    }

    /// AVCaptureAudioDataOutput needs a delegate for audio to flow; samples themselves are ignored.
    private final class SampleSink: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {}

    private var taps: [String: Tap] = [:]
    private var timer: Timer?

    deinit { setActive([]) }

    /// Start meters for these input UIDs and stop all others.
    func setActive(_ uids: Set<String>) {
        guard uids.isEmpty || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    if granted { DispatchQueue.main.async { [weak self] in self?.setActive(uids) } }
                }
            }
            return
        }

        for uid in taps.keys where !uids.contains(uid) {
            taps[uid]?.session.stopRunning()
            taps[uid] = nil
            levels[uid] = nil
        }
        for uid in uids where taps[uid] == nil {
            // For audio devices, AVCaptureDevice.uniqueID is the Core Audio device UID.
            guard let device = AVCaptureDevice(uniqueID: uid),
                  // Never meter Bluetooth mics: opening one switches the headphones to headset mode
                  // and drags the system output back to them.
                  device.transportType != Int32(bitPattern: UInt32(kAudioDeviceTransportTypeBluetooth)),
                  device.transportType != Int32(bitPattern: UInt32(kAudioDeviceTransportTypeBluetoothLE)),
                  let input = try? AVCaptureDeviceInput(device: device) else { continue }
            let tap = Tap()
            tap.session.beginConfiguration()
            guard tap.session.canAddInput(input), tap.session.canAddOutput(tap.output) else { continue }
            tap.session.addInput(input)
            tap.output.setSampleBufferDelegate(tap.sink, queue: tap.queue)
            tap.session.addOutput(tap.output)
            tap.session.commitConfiguration()
            tap.queue.async { tap.session.startRunning() }
            taps[uid] = tap
        }

        if taps.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in self?.poll() }
        }
    }

    private func poll() {
        var next = levels
        for (uid, tap) in taps {
            guard let channels = tap.output.connection(with: .audio)?.audioChannels, !channels.isEmpty else { continue }
            let db = Double(channels.map(\.averagePowerLevel).max() ?? -160)
            let target = max(0, min(1, (db + 60) / 60))
            let current = levels[uid] ?? 0
            // Instant attack, smooth release (matches the Mic fader's meter).
            next[uid] = target > current ? target : current * 0.75 + target * 0.25
        }
        if next != levels { levels = next }
    }
}
