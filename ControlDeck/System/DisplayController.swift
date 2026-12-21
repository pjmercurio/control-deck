import AppKit
import CoreGraphics

struct DisplayInfo: Identifiable, Equatable {
    let id: CGDirectDisplayID
    let name: String
    let isBuiltIn: Bool
    var brightness: Double
    var controllable: Bool
    var note: String?
    var autoBrightness: Bool? = nil   // nil = not supported for this display
    /// Brightness goes through DisplayServices, as for the built-in panel. True for the built-in
    /// display and for Apple-protocol externals (LG UltraFine, Studio Display, Pro Display XDR),
    /// which don't answer DDC.
    var usesDisplayServices = false
}

/// Per-display brightness (DisplayServices for the built-in panel and Apple-protocol externals
/// such as the LG UltraFine, DDC for other externals)
/// plus Dark Mode, Night Shift and True Tone.
final class DisplayController: ObservableObject {
    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var darkMode = false
    @Published private(set) var nightShiftOn = false
    @Published private(set) var nightShiftStrength = 0.5
    @Published private(set) var trueToneOn = false

    private let nightShift = NightShift()
    private let trueTone = TrueTone()
    var nightShiftAvailable: Bool { nightShift.isAvailable }
    var trueToneAvailable: Bool { trueTone.isAvailable }

    // DDC state (main-thread only). Writes are serialized on ddcQueue and coalesced
    // so dragging a slider sends only the latest value once the previous write finishes.
    private let ddcQueue = DispatchQueue(label: "ControlDeck.ddc", qos: .userInitiated)
    private var ddc: [CGDirectDisplayID: DDCService] = [:]
    private var ddcMax: [CGDirectDisplayID: UInt16] = [:]
    private var pendingDDC: [CGDirectDisplayID: Double] = [:]
    private var ddcBusy: Set<CGDirectDisplayID> = []
    private var ddcScanned = false

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.ddcScanned = false
            self?.reloadDisplays()
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                                                            object: nil, queue: .main) { [weak self] _ in
            self?.darkMode = Appearance.isDark
        }
        reloadDisplays()
        refresh()
        // Cheap poll so the menu bar icon follows the brightness keys. Only publishes on change.
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.pollBuiltIn() }
    }

    /// Brightness of the main (menu bar) display, for the live menu bar icon.
    var mainDisplayBrightness: Double {
        (displays.first { $0.id == CGMainDisplayID() } ?? displays.first)?.brightness ?? 1
    }

    private func pollBuiltIn() {
        let auto = AutoBrightness.isOn
        for i in displays.indices where displays[i].usesDisplayServices {
            if let b = BuiltInBrightness.get(displays[i].id), abs(b - displays[i].brightness) > 0.005 {
                displays[i].brightness = b
            }
            if displays[i].isBuiltIn, displays[i].autoBrightness != auto { displays[i].autoBrightness = auto }
        }
    }

    func setAutoBrightness(_ id: CGDirectDisplayID, _ on: Bool) {
        AutoBrightness.set(on)
        update(id) { $0.autoBrightness = on }
    }

    /// Re-probe DDC (from the warning popover's Retry button).
    func rescanDDC() {
        ddcScanned = false
        reloadDisplays()
    }

    // MARK: Refresh

    /// Re-read everything that can change behind our back (brightness keys, Control Center, schedules).
    func refresh() {
        darkMode = Appearance.isDark
        nightShiftOn = nightShift.isOn
        nightShiftStrength = nightShift.strength
        trueToneOn = trueTone.isOn
        for i in displays.indices where displays[i].usesDisplayServices {
            if let b = BuiltInBrightness.get(displays[i].id) { displays[i].brightness = b }
        }
        refreshExternalBrightness()
    }

    private func reloadDisplays() {
        displays = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            if CGDisplayIsBuiltin(id) != 0 {
                let b = BuiltInBrightness.get(id)
                return DisplayInfo(id: id, name: screen.localizedName, isBuiltIn: true,
                                   brightness: b ?? 1, controllable: b != nil,
                                   note: b == nil ? "DisplayServices unavailable" : nil,
                                   autoBrightness: AutoBrightness.isOn, usesDisplayServices: true)
            }
            // Apple-protocol monitors (LG UltraFine, Studio Display, Pro Display XDR) take
            // brightness over USB through DisplayServices, like the built-in panel.
            if let b = BuiltInBrightness.get(id) {
                return DisplayInfo(id: id, name: screen.localizedName, isBuiltIn: false,
                                   brightness: b, controllable: true, note: nil, usesDisplayServices: true)
            }
            return DisplayInfo(id: id, name: screen.localizedName, isBuiltIn: false,
                               brightness: 1, controllable: false, note: "Connecting over DDC…")
        }
        // Built-in first, like Control Center.
        displays.sort { $0.isBuiltIn && !$1.isBuiltIn }
        scanDDC()
    }

    /// Finds external AVService proxies that answer a DDC brightness read and pairs them with external displays.
    private func scanDDC() {
        let externalIDs = displays.filter { !$0.usesDisplayServices }.map(\.id)
        guard !externalIDs.isEmpty else { return }
        ddcQueue.async { [weak self] in
            var responding: [(DDCService, UInt16, UInt16)] = []
            for service in DDCService.externalServices() {
                if let r = service.read(vcp: DDCService.brightnessVCP) {
                    responding.append((service, r.current, r.max))
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.ddc.removeAll()
                self.ddcMax.removeAll()
                // NOTE: pairing is by order. Exact with one external monitor; with several,
                // matching should use EDID vendor/product/serial (TODO if you add a second screen).
                for (id, entry) in zip(externalIDs, responding) {
                    self.ddc[id] = entry.0
                    self.ddcMax[id] = max(entry.2, 1)
                    self.update(id) {
                        $0.controllable = true
                        $0.note = nil
                        $0.brightness = Double(entry.1) / Double(max(entry.2, 1))
                    }
                }
                for id in externalIDs where self.ddc[id] == nil {
                    self.update(id) {
                        $0.controllable = false
                        $0.note = "The monitor didn't answer DDC/CI brightness requests."
                    }
                }
                self.ddcScanned = true
            }
        }
    }

    private func refreshExternalBrightness() {
        guard ddcScanned else { return }
        for (id, service) in ddc where !ddcBusy.contains(id) {
            ddcQueue.async { [weak self] in
                guard let r = service.read(vcp: DDCService.brightnessVCP) else { return }
                DispatchQueue.main.async {
                    guard let self, !self.ddcBusy.contains(id) else { return }
                    self.ddcMax[id] = max(r.max, 1)
                    self.update(id) { $0.brightness = Double(r.current) / Double(max(r.max, 1)) }
                }
            }
        }
    }

    // MARK: Brightness

    func setBrightness(_ id: CGDirectDisplayID, _ value: Double) {
        let v = max(0, min(1, value))
        guard let display = displays.first(where: { $0.id == id }), display.controllable else { return }
        update(id) { $0.brightness = v }
        if display.usesDisplayServices {
            BuiltInBrightness.set(id, v)
        } else {
            pendingDDC[id] = v
            if !ddcBusy.contains(id) { pumpDDC(id) }
        }
    }

    private func pumpDDC(_ id: CGDirectDisplayID) {
        guard let value = pendingDDC.removeValue(forKey: id), let service = ddc[id] else {
            ddcBusy.remove(id)
            return
        }
        ddcBusy.insert(id)
        let raw = UInt16((value * Double(ddcMax[id] ?? 100)).rounded())
        ddcQueue.async { [weak self] in
            service.write(vcp: DDCService.brightnessVCP, value: raw)
            DispatchQueue.main.async { self?.pumpDDC(id) }
        }
    }

    private func update(_ id: CGDirectDisplayID, _ change: (inout DisplayInfo) -> Void) {
        guard let i = displays.firstIndex(where: { $0.id == id }) else { return }
        change(&displays[i])
    }

    // MARK: Toggles

    func setDarkMode(_ on: Bool) {
        darkMode = on
        Appearance.setDark(on)
    }

    func setNightShift(_ on: Bool) {
        nightShiftOn = on
        nightShift.setOn(on)
    }

    func setNightShiftStrength(_ value: Double) {
        nightShiftStrength = value
        nightShift.setStrength(value)
    }

    func setTrueTone(_ on: Bool) {
        trueToneOn = on
        trueTone.setOn(on)
    }
}

/// Built-in keyboard backlight.
final class KeyboardBacklightController: ObservableObject {
    @Published private(set) var brightness: Double = 0
    @Published private(set) var autoBrightness: Bool?
    private let backlight = KeyboardBacklight()
    var isAvailable: Bool { backlight.isAvailable }

    init() {
        refresh()
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.isAvailable else { return }
            let b = self.backlight.brightness
            if abs(b - self.brightness) > 0.005 { self.brightness = b }
            let auto = self.backlight.autoBrightness
            if auto != self.autoBrightness { self.autoBrightness = auto }
        }
    }

    func refresh() {
        guard isAvailable else { return }
        brightness = backlight.brightness
        autoBrightness = backlight.autoBrightness
    }

    func setAutoBrightness(_ on: Bool) {
        autoBrightness = on
        backlight.setAutoBrightness(on)
    }

    func setBrightness(_ value: Double) {
        brightness = value
        backlight.setBrightness(value)
    }
}
