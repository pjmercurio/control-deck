import Foundation
import IOKit

/// System temperatures via the private IOHIDEventSystemClient API (same source as Stats / iStat):
/// thermal sensors are HID services with PrimaryUsagePage 0xFF00, PrimaryUsage 5, read as
/// temperature events (type 15). Sensor names differ per chip, so they're grouped into categories.
final class TempMonitor: ObservableObject {
    struct Reading: Identifiable, Equatable {
        let id: String        // category
        let label: String
        let celsius: Double
    }

    static let shared = TempMonitor()

    @Published private(set) var readings: [Reading] = []
    var cpu: Reading? { readings.first { $0.id == "cpu" } }
    var isAvailable: Bool { client != nil }

    /// Panel open.
    var isVisible = false { didSet { updatePolling() } }
    /// CPU thermometer shown in the menu bar (UserDefaults "cpuTempInMenuBar").
    private(set) var showsInMenuBar = UserDefaults.standard.bool(forKey: "cpuTempInMenuBar")
    private var defaultsObserver: NSObjectProtocol?

    private func updatePolling() {
        let shouldRun = isVisible || showsInMenuBar
        if shouldRun && timer == nil {
            sample()
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sample() }
        } else if !shouldRun {
            timer?.invalidate()
            timer = nil
        }
    }

    private var timer: Timer?

    // MARK: Private API

    private typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
    private typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?
    private typealias CopyPropertyFn = @convention(c) (UnsafeMutableRawPointer, CFString) -> UnsafeMutableRawPointer?
    private typealias CopyEventFn = @convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
    private typealias GetFloatFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Double

    private static let create = PrivateAPI.symbol(PrivateAPI.ioKit, "IOHIDEventSystemClientCreate", as: CreateFn.self)
    private static let setMatching = PrivateAPI.symbol(PrivateAPI.ioKit, "IOHIDEventSystemClientSetMatching", as: SetMatchingFn.self)
    private static let copyServices = PrivateAPI.symbol(PrivateAPI.ioKit, "IOHIDEventSystemClientCopyServices", as: CopyServicesFn.self)
    private static let copyProperty = PrivateAPI.symbol(PrivateAPI.ioKit, "IOHIDServiceClientCopyProperty", as: CopyPropertyFn.self)
    private static let copyEvent = PrivateAPI.symbol(PrivateAPI.ioKit, "IOHIDServiceClientCopyEvent", as: CopyEventFn.self)
    private static let getFloat = PrivateAPI.symbol(PrivateAPI.ioKit, "IOHIDEventGetFloatValue", as: GetFloatFn.self)

    private static let temperatureEvent: Int64 = 15
    private static let temperatureField = Int32(15 << 16)

    private let client: UnsafeMutableRawPointer?
    private var services: [(name: String, ref: AnyObject)] = []

    init() {
        guard let create = Self.create, let setMatching = Self.setMatching,
              let client = create(kCFAllocatorDefault) else {
            self.client = nil
            return
        }
        self.client = client
        let matching = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary
        _ = setMatching(client, matching)
        loadServices()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let on = UserDefaults.standard.bool(forKey: "cpuTempInMenuBar")
            if on != self.showsInMenuBar {
                self.showsInMenuBar = on
                self.updatePolling()
            }
        }
        updatePolling()
    }

    private func loadServices() {
        guard let client, let copyServices = Self.copyServices, let copyProperty = Self.copyProperty,
              let raw = copyServices(client) else { return }
        let array = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue() as [AnyObject]
        services = array.compactMap { service in
            let ptr = Unmanaged.passUnretained(service).toOpaque()
            guard let nameRaw = copyProperty(ptr, "Product" as CFString) else { return nil }
            guard let name = Unmanaged<AnyObject>.fromOpaque(nameRaw).takeRetainedValue() as? String else { return nil }
            return (name, service)
        }
    }

    // MARK: Sampling

    private func sample() {
        guard let copyEvent = Self.copyEvent, let getFloat = Self.getFloat else { return }
        if services.isEmpty { loadServices() }

        var byName: [String: Double] = [:]
        for service in services {
            let ptr = Unmanaged.passUnretained(service.ref).toOpaque()
            guard let event = copyEvent(ptr, Self.temperatureEvent, 0, 0) else { continue }
            let value = getFloat(event, Self.temperatureField)
            Unmanaged<AnyObject>.fromOpaque(event).release()
            // Ignore unplugged/placeholder sensors.
            if value > 5 && value < 130 { byName[service.name] = value }
        }

        let new = Self.categorize(byName)
        if new != readings { readings = new }
    }

    /// Sensor naming differs by chip (M1: "pACC MTR Temp Sensor2", "GPU MTR Temp Sensor1"…; later chips
    /// often only "PMU tdie*"). Take the hottest sensor in each category.
    private static func categorize(_ sensors: [String: Double]) -> [Reading] {
        func hottest(_ match: (String) -> Bool) -> Double? {
            sensors.filter { match($0.key.lowercased()) }.map(\.value).max()
        }
        var result: [Reading] = []
        let cpu = hottest { $0.contains("pacc") || $0.contains("eacc") } ?? hottest { $0.contains("tdie") }
        if let cpu { result.append(Reading(id: "cpu", label: "CPU", celsius: cpu)) }
        if let gpu = hottest({ $0.contains("gpu") }) { result.append(Reading(id: "gpu", label: "GPU", celsius: gpu)) }
        if let soc = hottest({ $0.contains("soc") || $0.contains("pmgr") }) {
            result.append(Reading(id: "soc", label: "SoC", celsius: soc))
        }
        if let ane = hottest({ $0.contains("ane") }) { result.append(Reading(id: "ane", label: "Neural", celsius: ane)) }
        if let ssd = hottest({ $0.contains("nand") }) { result.append(Reading(id: "ssd", label: "SSD", celsius: ssd)) }
        if let battery = hottest({ $0.contains("battery") || $0.contains("gas gauge") }) {
            result.append(Reading(id: "battery", label: "Battery", celsius: battery))
        }
        return result
    }
}
