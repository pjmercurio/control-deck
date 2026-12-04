import AppKit
import CoreAudio
import AudioToolbox

/// A persisted per-app output rule. Keyed by the app's bundle ID; the target is stored by
/// device UID (stable across reboots/replugs), not AudioDeviceID.
struct RouteRule: Codable, Hashable {
    var bundleID: String
    var appName: String
    var outputUID: String
    var volume: Double = 1        // 0…1, applied to the routed stream

    init(bundleID: String, appName: String, outputUID: String, volume: Double = 1) {
        self.bundleID = bundleID
        self.appName = appName
        self.outputUID = outputUID
        self.volume = volume
    }

    // Rules saved before `volume` existed decode with volume = 1.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        appName = try c.decode(String.self, forKey: .appName)
        outputUID = try c.decode(String.self, forKey: .outputUID)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
    }
}

struct AudioApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let icon: NSImage
    var hasAudioProcess: Bool
    var isPlaying: Bool
    var id: String { bundleID }
}

/// Per-app output routing with Core Audio process taps (macOS 14.2+):
/// tap the app's processes with `.mutedWhenTapped` (silences its normal output), then play the
/// tapped stream into a private aggregate device whose only sub-device is the chosen output.
final class AudioRouter: ObservableObject {
    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var rules: [String: RouteRule] = [:]
    @Published private(set) var errors: [String: String] = [:]   // bundleID -> last error

    private var routes: [String: ActiveRoute] = [:]
    private var reconcileScheduled = false
    private static let defaultsKey = "routeRules"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([RouteRule].self, from: data) {
            rules = Dictionary(uniqueKeysWithValues: saved.map { ($0.bundleID, $0) })
        }

        let system = AudioObjectID(kAudioObjectSystemObject)
        let onChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleReconcile() }
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDevices] {
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(system, &a, .main, onChange)
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.scheduleReconcile() }
        }
        reconcile()
    }

    // MARK: Public

    /// Pseudo bundle ID for macOS alert/UI sounds ("Play sound effects through").
    /// Routed by setting the system-output device, not with a tap.
    static let systemSoundsID = "controldeck.system-sounds"

    func outputUID(for bundleID: String) -> String? { rules[bundleID]?.outputUID }
    func volume(for bundleID: String) -> Double { rules[bundleID]?.volume ?? 1 }

    /// Pass nil to send the app back to the system default output.
    func setOutput(_ uid: String?, for app: AudioApp) {
        if let uid {
            let volume = rules[app.bundleID]?.volume
                ?? (app.bundleID == Self.systemSoundsID ? SystemSounds.alertVolume : 1)
            rules[app.bundleID] = RouteRule(bundleID: app.bundleID, appName: app.name, outputUID: uid, volume: volume)
        } else {
            rules[app.bundleID] = nil
        }
        save()
        reconcile()
    }

    /// Live volume change; no route rebuild.
    func setVolume(_ volume: Double, for bundleID: String) {
        guard rules[bundleID] != nil else { return }
        let v = max(0, min(1, volume))
        rules[bundleID]?.volume = v
        if bundleID == Self.systemSoundsID {
            SystemSounds.setAlertVolume(v)
        } else {
            routes[bundleID]?.setGain(v)
        }
        save()
    }

    func removeRule(_ bundleID: String) {
        rules[bundleID] = nil
        save()
        reconcile()
    }

    func removeAll() {
        rules.removeAll()
        save()
        reconcile()
    }

    func icon(for bundleID: String) -> NSImage {
        if bundleID == Self.systemSoundsID { return SystemSounds.icon }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }

    func refresh() { reconcile() }

    // MARK: Reconcile

    private func scheduleReconcile() {
        guard !reconcileScheduled else { return }
        reconcileScheduled = true
        // Debounce: process lists churn in bursts when apps start playing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.reconcileScheduled = false
            self?.reconcile()
        }
    }

    private func reconcile() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var processesByApp: [String: [AudioObjectID]] = [:]
        var playing: Set<String> = []

        for process in CAProcess.all() {
            let pid = CAProcess.pid(process)
            guard pid > 0, pid != ownPID, let owner = CAProcess.owningAppBundleID(pid: pid, process: process) else { continue }
            processesByApp[owner, default: []].append(process)
            if CAProcess.isRunningOutput(process) { playing.insert(owner) }
        }

        // App list: running regular apps + anything with a rule.
        var list: [String: AudioApp] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier, app.processIdentifier != ownPID else { continue }
            list[bundleID] = AudioApp(bundleID: bundleID, name: app.localizedName ?? bundleID,
                                      icon: app.icon ?? icon(for: bundleID),
                                      hasAudioProcess: processesByApp[bundleID] != nil,
                                      isPlaying: playing.contains(bundleID))
        }
        list[Self.systemSoundsID] = AudioApp(bundleID: Self.systemSoundsID, name: "System Sounds", icon: SystemSounds.icon,
                                             hasAudioProcess: true, isPlaying: false)
        for rule in rules.values where list[rule.bundleID] == nil {
            list[rule.bundleID] = AudioApp(bundleID: rule.bundleID, name: rule.appName, icon: icon(for: rule.bundleID),
                                           hasAudioProcess: false, isPlaying: false)
        }
        apps = list.values.sorted {
            if ($0.bundleID == Self.systemSoundsID) != ($1.bundleID == Self.systemSoundsID) {
                return $0.bundleID == Self.systemSoundsID
            }
            if $0.isPlaying != $1.isPlaying { return $0.isPlaying }
            if $0.hasAudioProcess != $1.hasAudioProcess { return $0.hasAudioProcess }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        // Routes: tear down stale ones, (re)build ones whose process set or target changed.
        let availableUIDs = Set(CAProcess.outputDeviceUIDs())
        for (bundleID, route) in routes {
            let rule = rules[bundleID]
            let processes = Set(processesByApp[bundleID] ?? [])
            if rule == nil || rule?.outputUID != route.outputUID || processes != route.processes
                || !availableUIDs.contains(route.outputUID) {
                route.stop()
                routes[bundleID] = nil
            }
        }
        applySystemSoundsRule(available: availableUIDs)
        for (bundleID, rule) in rules where routes[bundleID] == nil && bundleID != Self.systemSoundsID {
            guard let processes = processesByApp[bundleID], !processes.isEmpty else { continue }
            guard availableUIDs.contains(rule.outputUID) else {
                errors[bundleID] = "Output device not connected"
                continue
            }
            do {
                routes[bundleID] = try ActiveRoute(processes: Set(processes), outputUID: rule.outputUID,
                                                   label: rule.appName, volume: rule.volume)
                errors[bundleID] = nil
            } catch {
                errors[bundleID] = error.localizedDescription
                NSLog("ControlDeck: route for \(bundleID) failed: \(error)")
            }
        }
        for bundleID in errors.keys where rules[bundleID] == nil { errors[bundleID] = nil }
    }

    private var systemSoundsRouted = false

    /// System Sounds: point the system-output device at the rule's target; on removal, hand it back
    /// to the current default output.
    private func applySystemSoundsRule(available: Set<String>) {
        let id = Self.systemSoundsID
        if let rule = rules[id] {
            if available.contains(rule.outputUID) {
                SystemSounds.setOutput(uid: rule.outputUID)
                errors[id] = nil
                systemSoundsRouted = true
            } else {
                errors[id] = "Output device not connected"
            }
        } else if systemSoundsRouted {
            SystemSounds.followDefaultOutput()
            systemSoundsRouted = false
        }
    }

    private func save() {
        UserDefaults.standard.set(rules[Self.systemSoundsID] != nil, forKey: "systemSoundsRouted")
        if let data = try? JSONEncoder().encode(Array(rules.values)) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - One live route

struct RouteError: LocalizedError {
    let step: String
    let status: OSStatus
    var errorDescription: String? { "\(step) failed (\(status))" }
}

private func check(_ status: OSStatus, _ step: String) throws {
    if status != noErr { throw RouteError(step: step, status: status) }
}

final class ActiveRoute {
    let processes: Set<AudioObjectID>
    let outputUID: String

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "ControlDeck.route", qos: .userInteractive)

    private let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)

    func setGain(_ value: Double) { gain.pointee = Float(value) }

    init(processes: Set<AudioObjectID>, outputUID: String, label: String, volume: Double) throws {
        self.processes = processes
        self.outputUID = outputUID
        gain.initialize(to: Float(volume))

        let description = CATapDescription(stereoMixdownOfProcesses: Array(processes))
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true
        description.name = "ControlDeck: \(label)"

        var tap = AudioObjectID(kAudioObjectUnknown)
        if #available(macOS 14.2, *) {
            try check(AudioHardwareCreateProcessTap(description, &tap), "Create tap")
        } else {
            throw RouteError(step: "Per-app routing requires macOS 14.2", status: -1)
        }
        tapID = tap

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ControlDeck Route (\(label))",
            kAudioAggregateDeviceUIDKey: "\(CAProcess.ownAggregatePrefix)\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        do {
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg), "Create aggregate device")
        } catch {
            stop()
            throw error
        }
        aggregateID = agg

        // The aggregate's input streams are: the output device's own inputs (if any), then the tap.
        let skipInputs = CAProcess.inputStreamCount(uid: outputUID)

        let gain = self.gain
        let block: AudioDeviceIOBlock = { _, inInput, _, outOutput, _ in
            let g = gain.pointee
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInput))
            let outputs = UnsafeMutableAudioBufferListPointer(outOutput)
            for o in 0..<outputs.count {
                let out = outputs[o]
                guard let outData = out.mData?.assumingMemoryBound(to: Float32.self) else { continue }
                let outCh = max(Int(out.mNumberChannels), 1)
                let outFrames = Int(out.mDataByteSize) / (MemoryLayout<Float32>.size * outCh)
                let i = skipInputs + o
                guard i < inputs.count, let inRaw = inputs[i].mData else {
                    memset(outData, 0, Int(out.mDataByteSize))
                    continue
                }
                let inp = inputs[i]
                let inData = inRaw.assumingMemoryBound(to: Float32.self)
                let inCh = max(Int(inp.mNumberChannels), 1)
                let inFrames = Int(inp.mDataByteSize) / (MemoryLayout<Float32>.size * inCh)
                let frames = min(inFrames, outFrames)
                // Channel-map tap (stereo) onto however many channels the device exposes.
                for f in 0..<frames {
                    for c in 0..<outCh {
                        outData[f * outCh + c] = (c < inCh ? inData[f * inCh + c] : (inCh == 1 ? inData[f] : 0)) * g
                    }
                }
                if frames < outFrames {
                    (outData + frames * outCh).update(repeating: 0, count: (outFrames - frames) * outCh)
                }
            }
        }

        do {
            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue, block), "Create IO proc")
            try check(AudioDeviceStart(aggregateID, procID), "Start device")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
        }
        procID = nil
        aggregateID = kAudioObjectUnknown
        tapID = kAudioObjectUnknown
    }

    deinit {
        stop()
        gain.deallocate()
    }
}

// MARK: - System Sounds

enum SystemSounds {
    static var icon: NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.systemPink]))
        return NSImage(systemSymbolName: "bell.badge.fill", accessibilityDescription: "System Sounds")?
            .withSymbolConfiguration(config) ?? NSImage()
    }

    private static func setDevice(_ selector: AudioObjectPropertySelector, _ id: AudioDeviceID) {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        var device = id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &device)
    }

    static func setOutput(uid: String) {
        guard let device = AudioDevices.all().first(where: { $0.uid == uid }) else { return }
        setDevice(kAudioHardwarePropertyDefaultSystemOutputDevice, device.id)
    }

    static func followDefaultOutput() {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr else { return }
        setDevice(kAudioHardwarePropertyDefaultSystemOutputDevice, id)
    }

    /// Alert volume (Sound settings → "Alert volume"), 0…1. StandardAdditions, so no Automation prompt.
    static var alertVolume: Double {
        var error: NSDictionary?
        let result = NSAppleScript(source: "alert volume of (get volume settings)")?.executeAndReturnError(&error)
        guard let value = result?.int32Value, error == nil else { return 1 }
        return Double(value) / 100
    }

    static func setAlertVolume(_ value: Double) {
        var error: NSDictionary?
        NSAppleScript(source: "set volume alert volume \(Int((value * 100).rounded()))")?.executeAndReturnError(&error)
        if let error { NSLog("ControlDeck: alert volume failed: \(error)") }
    }
}

// MARK: - Core Audio process helpers

enum CAProcess {
    static let ownAggregatePrefix = "io.paulmercur.ControlDeck.route."

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                   _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    /// All processes Core Audio currently knows about (anything that has opened an audio client).
    static func all() -> [AudioObjectID] {
        objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
    }

    static func pid(_ process: AudioObjectID) -> pid_t {
        var a = address(kAudioProcessPropertyPID)
        var pid: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        AudioObjectGetPropertyData(process, &a, 0, nil, &size, &pid)
        return pid
    }

    static func isRunningOutput(_ process: AudioObjectID) -> Bool {
        var a = address(kAudioProcessPropertyIsRunningOutput)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(process, &a, 0, nil, &size, &running)
        return running != 0
    }

    static func isRunningInput(_ process: AudioObjectID) -> Bool {
        var a = address(kAudioProcessPropertyIsRunningInput)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(process, &a, 0, nil, &size, &running)
        return running != 0
    }

    /// Devices the process is currently using in the given scope (input or output).
    static func devices(of process: AudioObjectID, scope: AudioObjectPropertyScope) -> [AudioObjectID] {
        objectList(process, kAudioProcessPropertyDevices, scope)
    }

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsiblePID: ResponsibleFn? = {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(p, to: ResponsibleFn.self)
    }()

    /// Maps helper processes (Chrome Helper, WebKit GPU process, Electron renderers…) to the app the user sees.
    static func owningAppBundleID(pid: pid_t, process: AudioObjectID) -> String? {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            return app.bundleIdentifier
        }
        if let responsiblePID, case let owner = responsiblePID(pid), owner > 0,
           let app = NSRunningApplication(processIdentifier: owner), app.activationPolicy == .regular {
            return app.bundleIdentifier
        }
        // Fallback: bundle-ID prefix (com.google.Chrome.helper -> com.google.Chrome).
        guard let bundle = string(process, kAudioProcessPropertyBundleID), !bundle.isEmpty else { return nil }
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { bundle.hasPrefix($0 + ".") }
            .max { $0.count < $1.count }
    }

    static func outputDeviceUIDs() -> [String] {
        objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).compactMap { id in
            guard !objectList(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty else { return nil }
            return string(id, kAudioDevicePropertyDeviceUID)
        }
    }

    static func inputStreamCount(uid: String) -> Int {
        for id in objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        where string(id, kAudioDevicePropertyDeviceUID) == uid {
            return objectList(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).count
        }
        return 0
    }
}
