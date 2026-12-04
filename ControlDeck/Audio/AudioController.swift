import AppKit
import CoreAudio
import AudioToolbox

struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32

    var symbol: String {
        switch transport {
        case UInt32(kAudioDeviceTransportTypeBuiltIn): return "laptopcomputer"
        case UInt32(kAudioDeviceTransportTypeDisplayPort),
             UInt32(kAudioDeviceTransportTypeHDMI): return "display"
        case UInt32(kAudioDeviceTransportTypeBluetooth),
             UInt32(kAudioDeviceTransportTypeBluetoothLE): return "headphones"
        case UInt32(kAudioDeviceTransportTypeAirPlay): return "airplayaudio"
        case UInt32(kAudioDeviceTransportTypeVirtual),
             UInt32(kAudioDeviceTransportTypeAggregate): return "waveform"
        case UInt32(kAudioDeviceTransportTypeUSB): return "cable.connector"
        default: return "speaker.wave.2"
        }
    }
}

/// Output device list, default output, volume and mute. Public CoreAudio only.
final class AudioController: ObservableObject {
    @Published private(set) var devices: [AudioOutputDevice] = []
    @Published private(set) var currentID: AudioDeviceID = kAudioObjectUnknown
    @Published private(set) var volume: Double = 0
    @Published private(set) var muted = false
    @Published private(set) var volumeSettable = false
    @Published private(set) var muteSettable = false

    private var deviceListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    // MARK: Volume feedback sound

    private var lastLevelDevice: AudioDeviceID?
    private var feedbackWork: DispatchWorkItem?
    private lazy var feedbackSound: NSSound? = Bundle.main.url(forResource: "volume", withExtension: "aiff")
        .flatMap { NSSound(contentsOf: $0, byReference: true) }

    /// macOS's own "Play feedback when volume is changed" (Sound settings). Re-read every time.
    private static var systemFeedbackEnabled: Bool {
        let key = "com.apple.sound.beep.feedback" as CFString
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return (CFPreferencesCopyAppValue(key, kCFPreferencesAnyApplication) as? Int ?? 0) != 0
    }

    /// Plays volume.aiff once the volume settles (~0.12 s after the last change), like the system
    /// feedback: one pop per key press, one at the end of a drag. Skipped when the system setting is on
    /// (no double pop), when ControlDeck's toggle is off, or when muted / at zero.
    private func volumeDidChange() {
        guard UserDefaults.standard.object(forKey: "volumeChangeSound") as? Bool ?? true,
              !Self.systemFeedbackEnabled else { return }
        feedbackWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.muted, self.volume > 0.001, let sound = self.feedbackSound else { return }
            sound.stop()
            sound.play()
        }
        feedbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// Output volume of non-default outputs that have routed apps (shown as extra faders).
    @Published private(set) var otherVolumes: [AudioDeviceID: Double] = [:]
    @Published private(set) var otherSettable: Set<AudioDeviceID> = []

    func refreshOtherVolumes(_ ids: [AudioDeviceID]) {
        var volumes: [AudioDeviceID: Double] = [:]
        var settable: Set<AudioDeviceID> = []
        for id in ids {
            var a = Self.volumeAddress
            guard AudioObjectHasProperty(id, &a) else { continue }
            volumes[id] = Double(Self.get(id, a, Float32(0)) ?? 0)
            if Self.isSettable(id, a) { settable.insert(id) }
        }
        if volumes != otherVolumes { otherVolumes = volumes }
        if settable != otherSettable { otherSettable = settable }
    }

    func setVolume(_ value: Double, for id: AudioDeviceID) {
        guard otherSettable.contains(id) else { return }
        var v = Float32(max(0, min(1, value)))
        var a = Self.volumeAddress
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        otherVolumes[id] = Double(v)
    }

    init() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let onChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refreshAll() }
        var devs = Self.addr(kAudioHardwarePropertyDevices)
        var def = Self.addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(system, &devs, .main, onChange)
        AudioObjectAddPropertyListenerBlock(system, &def, .main, onChange)
        self.refreshAll()
    }

    // MARK: Public

    func select(_ device: AudioOutputDevice) {
        var a = Self.addr(kAudioHardwarePropertyDefaultOutputDevice)
        var id = device.id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        // Keep alert sounds following the main output, like the native menu does,
        // unless System Sounds has its own route in Advanced Audio Routing.
        if !UserDefaults.standard.bool(forKey: "systemSoundsRouted") {
            var sys = Self.addr(kAudioHardwarePropertyDefaultSystemOutputDevice)
            AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &sys, 0, nil,
                                       UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        }
    }

    func setVolume(_ value: Double) {
        guard volumeSettable else { return }
        var v = Float32(max(0, min(1, value)))
        var a = Self.volumeAddress
        AudioObjectSetPropertyData(currentID, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        let changed = abs(Double(v) - volume) > 0.0005
        volume = Double(v)
        if muted && v > 0 { setMuted(false) }
        if changed { volumeDidChange() }
    }

    func setMuted(_ value: Bool) {
        guard muteSettable else { return }
        var m: UInt32 = value ? 1 : 0
        var a = Self.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        AudioObjectSetPropertyData(currentID, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
        muted = value
    }

    // MARK: Refresh

    private func refreshAll() {
        devices = Self.outputDevices()
        let newID = Self.get(AudioObjectID(kAudioObjectSystemObject),
                             Self.addr(kAudioHardwarePropertyDefaultOutputDevice),
                             AudioDeviceID(kAudioObjectUnknown)) ?? kAudioObjectUnknown
        if newID != currentID {
            currentID = newID
            rebindDeviceListeners()
        }
        refreshLevels()
    }

    private func refreshLevels() {
        let id = currentID
        var va = Self.volumeAddress
        if AudioObjectHasProperty(id, &va) {
            let newVolume = Double(Self.get(id, va, Float32(0)) ?? 0)
            // Changes from outside ControlDeck (volume keys, Control Center). Not on device switches.
            if lastLevelDevice == id && abs(newVolume - volume) > 0.0005 { volumeDidChange() }
            lastLevelDevice = id
            volume = newVolume
            volumeSettable = Self.isSettable(id, va)
        } else {
            volume = 1
            volumeSettable = false
        }
        var ma = Self.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        if AudioObjectHasProperty(id, &ma) {
            muted = (Self.get(id, ma, UInt32(0)) ?? 0) != 0
            muteSettable = Self.isSettable(id, ma)
        } else {
            muted = false
            muteSettable = false
        }
    }

    private func rebindDeviceListeners() {
        for (obj, addr, block) in deviceListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(obj, &a, .main, block)
        }
        deviceListeners.removeAll()
        guard currentID != kAudioObjectUnknown else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refreshLevels() }
        for addr in [Self.volumeAddress, Self.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)] {
            var a = addr
            if AudioObjectAddPropertyListenerBlock(currentID, &a, .main, block) == noErr {
                deviceListeners.append((currentID, addr, block))
            }
        }
    }

    // MARK: CoreAudio helpers

    private static var volumeAddress: AudioObjectPropertyAddress {
        addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
    }

    static func addr(_ selector: AudioObjectPropertySelector,
                             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T>(_ obj: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &a, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    static func isSettable(_ obj: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var a = address
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(obj, &a, &settable) == noErr && settable.boolValue
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = addr(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func outputDevices() -> [AudioOutputDevice] { devices(scope: kAudioObjectPropertyScopeOutput) }

    /// Visible devices that have streams in `scope` (output or input).
    static func devices(scope: AudioObjectPropertyScope) -> [AudioOutputDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = addr(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            var streams = addr(kAudioDevicePropertyStreams, scope)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            // Skip devices macOS hides from the user (e.g. CADefaultDeviceAggregate).
            if let hidden = get(id, addr(kAudioDevicePropertyIsHidden), UInt32(0)), hidden != 0 { return nil }
            let uid = string(id, kAudioDevicePropertyDeviceUID) ?? ""
            // Hide ControlDeck's own private routing aggregates.
            if uid.hasPrefix(CAProcess.ownAggregatePrefix) { return nil }
            let transport = get(id, addr(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
            return AudioOutputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Unknown", transport: transport)
        }
    }
}
