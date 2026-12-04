import Foundation
import IOKit
import IOKit.ps

struct BatteryInfo: Equatable {
    var percent: Int
    var isCharging: Bool
    var isPluggedIn: Bool
    var isCharged: Bool
    var minutesToEmpty: Int?
    var minutesToFull: Int?
    var condition: String?        // IOPS health: "Good" / "Fair" / "Poor"
    var lowPowerMode: Bool

    // From the AppleSmartBattery IORegistry entry (nil if unavailable).
    var cycleCount: Int?
    var healthPercent: Int?       // full-charge capacity vs design capacity
    var temperatureC: Double?
    var voltage: Double?          // volts
    var amperage: Double?         // amps; negative while discharging
    var adapterWatts: Int?
    var systemPowerIn: Double?    // watts drawn from the adapter by the whole system

    /// Watts flowing into (+) or out of (−) the battery.
    var batteryWatts: Double? {
        guard let voltage, let amperage else { return nil }
        return voltage * amperage
    }
}

/// Public IOPowerSources for state/time, AppleSmartBattery for the detailed numbers.
/// Owned by the panel (not the App), so its 5 s refresh doesn't redraw the menu bar icon.
final class BatteryMonitor: ObservableObject {
    @Published private(set) var info: BatteryInfo?

    private var timer: Timer?
    private var runLoopSource: CFRunLoopSource?

    init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        // Power draw changes continuously; IOPS notifications only fire on state changes.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil,
                                               queue: .main) { [weak self] _ in self?.refresh() }
    }

    deinit {
        timer?.invalidate()
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode) }
    }

    func refresh() {
        let new = Self.read()
        if new != info { info = new }
    }

    private static func read() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as NSArray? else { return nil }

        var description: [String: Any]?
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            description = d
        }
        guard let d = description else { return nil }   // desktop Mac: no battery section

        let current = d[kIOPSCurrentCapacityKey] as? Int ?? 0
        let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
        let toEmpty = d[kIOPSTimeToEmptyKey] as? Int ?? -1
        let toFull = d[kIOPSTimeToFullChargeKey] as? Int ?? -1

        var info = BatteryInfo(
            percent: max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current,
            isCharging: d[kIOPSIsChargingKey] as? Bool ?? false,
            isPluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
            isCharged: d[kIOPSIsChargedKey] as? Bool ?? false,
            minutesToEmpty: toEmpty > 0 ? toEmpty : nil,
            minutesToFull: toFull > 0 ? toFull : nil,
            condition: d[kIOPSBatteryHealthKey] as? String,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )

        if let r = smartBatteryProperties() {
            func int(_ key: String) -> Int? { (r[key] as? NSNumber)?.intValue }
            info.cycleCount = int("CycleCount")
            if let design = int("DesignCapacity"), design > 0,
               let full = int("NominalChargeCapacity") ?? int("AppleRawMaxCapacity") {
                info.healthPercent = Swift.min(100, Int((Double(full) / Double(design) * 100).rounded()))
            }
            if let t = int("Temperature") { info.temperatureC = Double(t) / 100 }       // centi-°C
            if let mv = int("Voltage") { info.voltage = Double(mv) / 1000 }
            // Amperage is stored as an unsigned 64-bit value; reinterpret as signed mA.
            if let ma = (r["InstantAmperage"] as? NSNumber ?? r["Amperage"] as? NSNumber)?.int64Value {
                info.amperage = Double(ma) / 1000
            }
            if let adapter = r["AdapterDetails"] as? [String: Any], let watts = (adapter["Watts"] as? NSNumber)?.intValue, watts > 0 {
                info.adapterWatts = watts
            }
            if let telemetry = r["PowerTelemetryData"] as? [String: Any],
               let mw = (telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue, mw > 0 {
                info.systemPowerIn = mw / 1000
            }
        }
        return info
    }

    private static func smartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
        return props?.takeRetainedValue() as? [String: Any]
    }
}
