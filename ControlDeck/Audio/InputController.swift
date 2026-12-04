import Foundation
import CoreAudio
import AudioToolbox

/// Current system input (microphone): device list, selection, and input volume.
/// Owned by the panel, so input-level changes don't redraw the menu bar icon.
final class InputController: ObservableObject {
    @Published private(set) var devices: [AudioOutputDevice] = []
    @Published private(set) var currentID: AudioDeviceID = kAudioObjectUnknown
    @Published private(set) var volume: Double = 0
    @Published private(set) var volumeSettable = false
    @Published private(set) var muted = false

    var current: AudioOutputDevice? { devices.first { $0.id == currentID } }

    /// Input volume of non-default inputs that ControlDeck shows faders for (routed inputs).
    @Published private(set) var otherVolumes: [AudioDeviceID: Double] = [:]
    @Published private(set) var otherSettable: Set<AudioDeviceID> = []

    func refreshOtherVolumes(_ ids: [AudioDeviceID]) {
        var volumes: [AudioDeviceID: Double] = [:]
        var settable: Set<AudioDeviceID> = []
        for id in ids {
            var a = Self.volumeAddress
            guard AudioObjectHasProperty(id, &a) else { continue }
            volumes[id] = Double(AudioController.get(id, a, Float32(0)) ?? 0)
            if AudioController.isSettable(id, a) { settable.insert(id) }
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

    private var volumeListener: (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)?

    private static var volumeAddress: AudioObjectPropertyAddress {
        AudioController.addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeInput)
    }
    private static var muteAddress: AudioObjectPropertyAddress {
        AudioController.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
    }

    init() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let onChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        var devs = AudioController.addr(kAudioHardwarePropertyDevices)
        var def = AudioController.addr(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectAddPropertyListenerBlock(system, &devs, .main, onChange)
        AudioObjectAddPropertyListenerBlock(system, &def, .main, onChange)
        refresh()
    }

    func select(_ device: AudioOutputDevice) {
        var a = AudioController.addr(kAudioHardwarePropertyDefaultInputDevice)
        var id = device.id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    func setVolume(_ value: Double) {
        guard volumeSettable else { return }
        var v = Float32(max(0, min(1, value)))
        var a = Self.volumeAddress
        AudioObjectSetPropertyData(currentID, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        volume = Double(v)
    }

    func refresh() {
        devices = AudioController.devices(scope: kAudioObjectPropertyScopeInput)
        let newID = AudioController.get(AudioObjectID(kAudioObjectSystemObject),
                                        AudioController.addr(kAudioHardwarePropertyDefaultInputDevice),
                                        AudioDeviceID(kAudioObjectUnknown)) ?? kAudioObjectUnknown
        if newID != currentID {
            currentID = newID
            rebindListener()
        }
        refreshLevel()
    }

    private func refreshLevel() {
        var va = Self.volumeAddress
        if currentID != kAudioObjectUnknown, AudioObjectHasProperty(currentID, &va) {
            volume = Double(AudioController.get(currentID, va, Float32(0)) ?? 0)
            volumeSettable = AudioController.isSettable(currentID, va)
        } else {
            volume = 1
            volumeSettable = false
        }
        var ma = Self.muteAddress
        muted = AudioObjectHasProperty(currentID, &ma) && (AudioController.get(currentID, ma, UInt32(0)) ?? 0) != 0
    }

    private func rebindListener() {
        if let listener = volumeListener {
            var a = listener.1
            AudioObjectRemovePropertyListenerBlock(listener.0, &a, .main, listener.2)
            volumeListener = nil
        }
        guard currentID != kAudioObjectUnknown else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refreshLevel() }
        var a = Self.volumeAddress
        if AudioObjectAddPropertyListenerBlock(currentID, &a, .main, block) == noErr {
            volumeListener = (currentID, Self.volumeAddress, block)
        }
    }
}
