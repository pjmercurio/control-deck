import CoreAudio

enum ChannelKind {
    case output       // volume / routed outputs
    case input        // mic / routed inputs
    case brightness   // displays / keyboard
}

/// The panel's fader columns, in order — shared by the panel and the live menu bar icon
/// so both always show the same channels:
/// Volume, routed outputs, Mic, routed inputs, controllable displays, keyboard.
enum ChannelLevels {
    /// Output devices that custom routes send audio to, other than the main output.
    static func routedOutputs(audio: AudioController, router: AudioRouter) -> [AudioOutputDevice] {
        let uids = Set(router.rules.values.map(\.outputUID))
        return audio.devices.filter { uids.contains($0.uid) && $0.id != audio.currentID }
    }

    /// Real inputs used by an enabled mic feed or by an app recording from a non-default input,
    /// other than the current system input.
    static func routedInputs(input: InputController, mics: MicRouter) -> [AudioOutputDevice] {
        var uids = Set(mics.feeds.filter(\.enabled).map(\.sourceUID))
        uids.formUnion(mics.inputUses.map(\.deviceUID))
        let virtualTypes = [UInt32(kAudioDeviceTransportTypeVirtual), UInt32(kAudioDeviceTransportTypeAggregate)]
        return input.devices.filter {
            uids.contains($0.uid) && $0.id != input.currentID && !virtualTypes.contains($0.transport)
        }
    }

    /// Current value (0…1) of every fader column, in panel order.
    static func levels(audio: AudioController, displays: DisplayController, keyboard: KeyboardBacklightController,
                       input: InputController, router: AudioRouter, mics: MicRouter) -> [Double] {
        channels(audio: audio, displays: displays, keyboard: keyboard, input: input, router: router, mics: mics).map(\.value)
    }

    /// Value and kind of every fader column, in panel order.
    static func channels(audio: AudioController, displays: DisplayController, keyboard: KeyboardBacklightController,
                         input: InputController, router: AudioRouter, mics: MicRouter) -> [(value: Double, kind: ChannelKind)] {
        var levels: [Double] = []
        var kinds: [ChannelKind] = []
        levels.append(audio.muted ? 0 : (audio.volumeSettable ? audio.volume : 1))

        for device in routedOutputs(audio: audio, router: router) {
            let routeVolume = router.rules.values.filter { $0.outputUID == device.uid }.map(\.volume).max() ?? 1
            levels.append(audio.otherSettable.contains(device.id) ? (audio.otherVolumes[device.id] ?? routeVolume)
                                                                   : routeVolume)
        }

        let outputCount = levels.count
        levels.append(input.volume)

        for device in routedInputs(input: input, mics: mics) {
            let feedGain = mics.feeds.first { $0.enabled && $0.sourceUID == device.uid }.map { $0.gain / 2 } ?? 1
            levels.append(input.otherSettable.contains(device.id) ? (input.otherVolumes[device.id] ?? feedGain) : feedGain)
        }

        let audioCount = levels.count
        for display in displays.displays where display.isBuiltIn || display.controllable {
            levels.append(display.brightness)
        }
        if keyboard.isAvailable { levels.append(keyboard.brightness) }
        kinds = levels.indices.map { $0 < outputCount ? .output : $0 < audioCount ? .input : .brightness }
        return Array(zip(levels, kinds)).map { (value: $0.0, kind: $0.1) }
    }
}
