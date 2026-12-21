import AppKit
import CoreAudio
import AudioToolbox

/// A "mic feed": capture a real input and play it into a virtual loopback device (e.g. BlackHole 2ch).
/// Any app that picks that virtual device as its microphone hears the chosen input.
struct MicFeed: Codable, Identifiable, Hashable {
    var id = UUID()
    var sourceUID: String
    var virtualUID: String
    var enabled = true
    var gain: Double = 1          // 0…2 (up to +6 dB boost for quiet mics)

    init(sourceUID: String, virtualUID: String) {
        self.sourceUID = sourceUID
        self.virtualUID = virtualUID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        sourceUID = try c.decode(String.self, forKey: .sourceUID)
        virtualUID = try c.decode(String.self, forKey: .virtualUID)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        gain = try c.decodeIfPresent(Double.self, forKey: .gain) ?? 1
    }
}

struct AudioDeviceInfo: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    let inputStreams: Int
    let outputStreams: Int

    var isVirtual: Bool { transport == UInt32(kAudioDeviceTransportTypeVirtual) }
    var symbol: String {
        switch transport {
        case UInt32(kAudioDeviceTransportTypeBuiltIn): return "laptopcomputer"
        case UInt32(kAudioDeviceTransportTypeUSB): return "cable.connector"
        case UInt32(kAudioDeviceTransportTypeBluetooth), UInt32(kAudioDeviceTransportTypeBluetoothLE): return "headphones"
        case UInt32(kAudioDeviceTransportTypeVirtual): return "waveform"
        default: return "mic"
        }
    }
}

/// An app currently recording from an input other than the system default.
struct InputUse: Identifiable, Hashable {
    let bundleID: String
    let appName: String
    let deviceUID: String
    let deviceName: String
    var id: String { bundleID + deviceUID }
}

/// Live peak levels per feed. Kept separate from MicRouter so 10 Hz meter updates
/// only redraw the meters, not everything observing the router (e.g. the menu bar icon).
final class FeedMeter: ObservableObject {
    @Published var levels: [UUID: Float] = [:]
}

final class MicRouter: ObservableObject {
    @Published private(set) var feeds: [MicFeed] = []
    @Published private(set) var sources: [AudioDeviceInfo] = []        // devices with inputs
    @Published private(set) var virtualDevices: [AudioDeviceInfo] = [] // loopback targets
    @Published private(set) var errors: [UUID: String] = [:]
    @Published private(set) var inputUses: [InputUse] = []
    @Published private(set) var defaultInputUID: String?

    let meter = FeedMeter()
    private var engines: [UUID: FeedEngine] = [:]
    private var meterTimer: Timer?
    private var reconcileScheduled = false
    private static let defaultsKey = "micFeeds"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([MicFeed].self, from: data) {
            feeds = saved
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        let onChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleReconcile() }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyProcessObjectList,
                         kAudioHardwarePropertyDefaultInputDevice] {
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(system, &a, .main, onChange)
        }
        reconcile()
    }

    // MARK: Public

    var canAddFeed: Bool { !virtualDevices.isEmpty && !sources.isEmpty }

    func addFeed() {
        guard let virtual = virtualDevices.first,
              let source = sources.first(where: { $0.uid == defaultInputUID && $0.uid != virtual.uid })
                ?? sources.first(where: { $0.uid != virtual.uid }) else { return }
        feeds.append(MicFeed(sourceUID: source.uid, virtualUID: virtual.uid))
        commit()
    }

    func update(_ feed: MicFeed) {
        guard let i = feeds.firstIndex(where: { $0.id == feed.id }) else { return }
        feeds[i] = feed
        engines[feed.id]?.stop()
        engines[feed.id] = nil   // rebuilt by reconcile with the new devices
        commit()
    }

    /// Live gain change; doesn't restart the feed.
    func setGain(_ gain: Double, for feed: MicFeed) {
        guard let i = feeds.firstIndex(where: { $0.id == feed.id }) else { return }
        feeds[i].gain = max(0, min(2, gain))
        engines[feed.id]?.setGain(feeds[i].gain)
        if let data = try? JSONEncoder().encode(feeds) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }

    func remove(_ feed: MicFeed) {
        feeds.removeAll { $0.id == feed.id }
        commit()
    }

    /// Makes the virtual device the system input, so apps that just follow the default get the feed too.
    func makeSystemInput(_ uid: String) {
        guard let device = (sources + virtualDevices).first(where: { $0.uid == uid }) else { return }
        var id = device.id
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    func name(of uid: String) -> String {
        (sources + virtualDevices).first { $0.uid == uid }?.name ?? "Disconnected device"
    }

    func refresh() { reconcile() }

    // MARK: Reconcile

    private func commit() {
        if let data = try? JSONEncoder().encode(feeds) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
        reconcile()
    }

    private func scheduleReconcile() {
        guard !reconcileScheduled else { return }
        reconcileScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.reconcileScheduled = false
            self?.reconcile()
        }
    }

    private func reconcile() {
        let all = AudioDevices.all().filter { !$0.uid.hasPrefix(CAProcess.ownAggregatePrefix) }
        sources = all.filter { $0.inputStreams > 0 }
        virtualDevices = all.filter { $0.isVirtual && $0.inputStreams > 0 && $0.outputStreams > 0 }
        defaultInputUID = AudioDevices.defaultInputUID()
        let present = Set(all.map(\.uid))

        // Stop engines for feeds that were removed, disabled, or lost a device.
        for (id, engine) in engines {
            let feed = feeds.first { $0.id == id }
            if feed == nil || feed?.enabled == false
                || !present.contains(engine.sourceUID) || !present.contains(engine.virtualUID) {
                engine.stop()
                engines[id] = nil
            }
        }
        // Start engines that should be running.
        for feed in feeds where feed.enabled && engines[feed.id] == nil {
            guard present.contains(feed.sourceUID), present.contains(feed.virtualUID) else {
                errors[feed.id] = "Device not connected"
                continue
            }
            guard feed.sourceUID != feed.virtualUID else {
                errors[feed.id] = "Source and destination are the same device"
                continue
            }
            do {
                engines[feed.id] = try FeedEngine(sourceUID: feed.sourceUID, virtualUID: feed.virtualUID, gain: feed.gain)
                errors[feed.id] = nil
            } catch {
                errors[feed.id] = error.localizedDescription
                NSLog("ControlDeck: mic feed failed: \(error)")
            }
        }
        for id in errors.keys where !feeds.contains(where: { $0.id == id && $0.enabled }) { errors[id] = nil }

        updateMeterTimer()
        inputUses = scanInputUses(devices: all)
    }

    private func updateMeterTimer() {
        if engines.isEmpty {
            meterTimer?.invalidate()
            meterTimer = nil
            meter.levels = [:]
        } else if meterTimer == nil {
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.meter.levels = self.engines.mapValues { $0.takePeak() }
            }
        }
    }

    /// Apps recording right now from something other than the system default input.
    private func scanInputUses(devices: [AudioDeviceInfo]) -> [InputUse] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let byID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        var uses: Set<InputUse> = []
        for process in CAProcess.all() where CAProcess.isRunningInput(process) {
            let pid = CAProcess.pid(process)
            guard pid > 0, pid != ownPID,
                  let bundleID = CAProcess.owningAppBundleID(pid: pid, process: process) else { continue }
            let appName = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName ?? bundleID
            for deviceID in CAProcess.devices(of: process, scope: kAudioObjectPropertyScopeInput) {
                guard let device = byID[deviceID], device.uid != defaultInputUID else { continue }
                uses.insert(InputUse(bundleID: bundleID, appName: appName, deviceUID: device.uid, deviceName: device.name))
            }
        }
        return uses.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }
}

// MARK: - Engine

/// Private aggregate = [source device (clock main), virtual device (drift-compensated)].
/// The IO proc copies the source's first input stream into the virtual device's first output stream.
final class FeedEngine {
    let sourceUID: String
    let virtualUID: String

    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "ControlDeck.micfeed", qos: .userInteractive)
    private let peak = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)

    func setGain(_ value: Double) { gain.pointee = Float(value) }

    init(sourceUID: String, virtualUID: String, gain initialGain: Double) throws {
        self.sourceUID = sourceUID
        self.virtualUID = virtualUID
        peak.initialize(to: 0)
        gain.initialize(to: Float(initialGain))

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ControlDeck Mic Feed",
            kAudioAggregateDeviceUIDKey: "\(CAProcess.ownAggregatePrefix)feed.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: sourceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: sourceUID],
                [kAudioSubDeviceUIDKey: virtualUID, kAudioSubDeviceDriftCompensationKey: 1],
            ],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        try checkStatus(AudioHardwareCreateAggregateDevice(description as CFDictionary, &agg), "Create aggregate device")
        aggregateID = agg

        // Aggregate stream order is sub-device order: source streams first, then the virtual device's.
        let sourceIn = AudioDevices.streamCount(uid: sourceUID, scope: kAudioObjectPropertyScopeInput)
        let sourceOut = AudioDevices.streamCount(uid: sourceUID, scope: kAudioObjectPropertyScopeOutput)
        let peak = self.peak
        let gain = self.gain

        let block: AudioDeviceIOBlock = { _, inInput, _, outOutput, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInput))
            let outputs = UnsafeMutableAudioBufferListPointer(outOutput)
            // Silence everything first so nothing leaks to the source device's own outputs.
            for buffer in outputs { if let d = buffer.mData { memset(d, 0, Int(buffer.mDataByteSize)) } }
            guard sourceIn > 0, inputs.count > 0, outputs.count > sourceOut else { return }
            let p = copyChannelMapped(from: inputs[0], to: outputs[sourceOut], gain: gain.pointee)
            if p > peak.pointee { peak.pointee = p }
        }

        do {
            try checkStatus(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue, block), "Create IO proc")
            try checkStatus(AudioDeviceStart(aggregateID, procID), "Start device")
        } catch {
            stop()
            throw error
        }
    }

    /// Peak since last call (0...1+), then reset.
    func takePeak() -> Float {
        let p = peak.pointee
        peak.pointee = 0
        return p
    }

    func stop() {
        guard aggregateID != kAudioObjectUnknown else { return }
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        AudioHardwareDestroyAggregateDevice(aggregateID)
        procID = nil
        aggregateID = kAudioObjectUnknown
    }

    deinit {
        stop()
        peak.deallocate()
        gain.deallocate()
    }
}

private func checkStatus(_ status: OSStatus, _ step: String) throws {
    if status != noErr { throw RouteError(step: step, status: status) }
}

/// Copies Float32 audio between buffers with possibly different channel counts
/// (mono mic → stereo BlackHole duplicates the channel). Returns the peak sample.
private func copyChannelMapped(from input: AudioBuffer, to output: AudioBuffer, gain: Float) -> Float {
    guard let inRaw = input.mData, let outRaw = output.mData else { return 0 }
    let inData = inRaw.assumingMemoryBound(to: Float32.self)
    let outData = outRaw.assumingMemoryBound(to: Float32.self)
    let inCh = max(Int(input.mNumberChannels), 1)
    let outCh = max(Int(output.mNumberChannels), 1)
    let frames = min(Int(input.mDataByteSize) / (4 * inCh), Int(output.mDataByteSize) / (4 * outCh))
    var peak: Float = 0
    for f in 0..<frames {
        for c in 0..<outCh {
            let sample = inData[f * inCh + (inCh == 1 ? 0 : min(c, inCh - 1))] * gain
            outData[f * outCh + c] = (inCh == 1 || c < inCh) ? sample : 0
            peak = max(peak, abs(sample))
        }
    }
    return peak
}

// MARK: - Device helpers

enum AudioDevices {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func count(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    static func all() -> [AudioDeviceInfo] {
        CAProcess.objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            var a = address(kAudioDevicePropertyTransportType)
            var transport: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(id, &a, 0, nil, &size, &transport)
            return AudioDeviceInfo(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid,
                                   transport: transport,
                                   inputStreams: count(id, kAudioObjectPropertyScopeInput),
                                   outputStreams: count(id, kAudioObjectPropertyScopeOutput))
        }
    }

    static func streamCount(uid: String, scope: AudioObjectPropertyScope) -> Int {
        guard let device = all().first(where: { $0.uid == uid }) else { return 0 }
        return scope == kAudioObjectPropertyScopeInput ? device.inputStreams : device.outputStreams
    }

    static func defaultOutputUID() -> String? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr else { return nil }
        return string(id, kAudioDevicePropertyDeviceUID)
    }

    static func defaultInputUID() -> String? {
        var a = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr else { return nil }
        return string(id, kAudioDevicePropertyDeviceUID)
    }
}
