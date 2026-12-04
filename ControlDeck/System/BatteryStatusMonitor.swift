import SwiftUI
import IOKit.ps

/// Coarse battery state for the menu bar icon. Deliberately minimal so the App (which owns it)
/// only re-renders when something visible in the icon changes — not on every power reading.
struct BatteryLevel: Equatable {
    var percent: Int
    var charging: Bool
    var pluggedIn: Bool
    var lowPower: Bool
}

final class BatteryStatusMonitor: ObservableObject {
    @Published private(set) var level: BatteryLevel?
    private var runLoopSource: CFRunLoopSource?
    private var timer: Timer?

    init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryStatusMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil,
                                               queue: .main) { [weak self] _ in self?.refresh() }
    }

    deinit {
        timer?.invalidate()
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode) }
    }

    func refresh() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as NSArray? else {
            if level != nil { level = nil }
            return
        }
        var new: BatteryLevel?
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maxCapacity = d[kIOPSMaxCapacityKey] as? Int ?? 100
            new = BatteryLevel(
                percent: maxCapacity > 0 ? Int((Double(current) / Double(maxCapacity) * 100).rounded()) : current,
                charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                pluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        }
        if new != level { level = new }
    }
}
