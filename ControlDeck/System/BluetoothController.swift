import AppKit
import IOBluetooth
import IOKit

struct BTDevice: Identifiable, Equatable {
    let id: String              // Bluetooth address
    let name: String
    let isConnected: Bool
    let symbol: String
    let battery: String?        // "95%" or "L 90%  R 88%  Case 40%"
    let batteryLevel: Int?      // lowest earbud / single value, for the glyph
}

/// Paired devices, connection state, power and battery levels.
/// Public IOBluetooth for devices/connect/disconnect; private IOBluetoothPreference* for the power switch
/// and private IOBluetoothDevice battery getters (AirPods etc.), with an IORegistry fallback for HID devices.
final class BluetoothController: NSObject, ObservableObject {
    @Published private(set) var devices: [BTDevice] = []
    @Published private(set) var poweredOn = true
    @Published private(set) var busy: Set<String> = []

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    private typealias GetPowerFn = @convention(c) () -> Int32
    private typealias SetPowerFn = @convention(c) (Int32) -> Void
    private static let framework = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW)
    private static let getPower = PrivateAPI.symbol(framework, "IOBluetoothPreferenceGetControllerPowerState", as: GetPowerFn.self)
    private static let setPower = PrivateAPI.symbol(framework, "IOBluetoothPreferenceSetControllerPowerState", as: SetPowerFn.self)

    var canTogglePower: Bool { Self.setPower != nil }

    override init() {
        super.init()
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self,
                                                         selector: #selector(deviceConnected(_:device:)))
        refresh()
    }

    deinit {
        connectNotification?.unregister()
        disconnectNotifications.values.forEach { $0.unregister() }
    }

    // MARK: Public

    func setPower(_ on: Bool) {
        guard let setPower = Self.setPower else { return }
        setPower(on ? 1 : 0)
        poweredOn = on
        // The controller takes a moment to come up / go down.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }
    }

    func toggleConnection(_ device: BTDevice) {
        guard let d = IOBluetoothDevice(addressString: device.id), !busy.contains(device.id) else { return }
        busy.insert(device.id)
        if d.isConnected() {
            d.closeConnection()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.busy.remove(device.id)
                self?.refresh()
            }
        } else {
            // Non-nil target makes this asynchronous; result arrives in connectionComplete(_:status:).
            let status = d.openConnection(self)
            if status != kIOReturnSuccess {
                busy.remove(device.id)
                refresh()
            }
        }
    }

    func refresh() {
        if let getPower = Self.getPower {
            poweredOn = getPower() != 0
        }

        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let hidBattery = Self.hidBatteryLevels()
        let list = paired.compactMap { d -> BTDevice? in
            guard let address = d.addressString else { return nil }
            let name = d.name ?? address
            let connected = d.isConnected()
            if connected { watchDisconnect(d) }
            let (text, level) = connected ? Self.battery(for: d, hid: hidBattery[name]) : (nil, nil)
            return BTDevice(id: address, name: name, isConnected: connected,
                            symbol: Self.symbol(for: d), battery: text, batteryLevel: level)
        }
        let sorted = list.sorted {
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        if sorted != devices { devices = sorted }
    }

    // MARK: Notifications

    @objc private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        watchDisconnect(device)
        refresh()
    }

    @objc private func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        if let address = device.addressString {
            disconnectNotifications[address]?.unregister()
            disconnectNotifications[address] = nil
        }
        refresh()
    }

    /// IOBluetoothDevice async-connect callback.
    @objc func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        if let address = device.addressString { busy.remove(address) }
        refresh()
    }

    private func watchDisconnect(_ device: IOBluetoothDevice) {
        guard let address = device.addressString, disconnectNotifications[address] == nil else { return }
        disconnectNotifications[address] = device.register(forDisconnectNotification: self,
                                                           selector: #selector(deviceDisconnected(_:device:)))
    }

    // MARK: Battery

    private static func battery(for d: IOBluetoothDevice, hid: Int?) -> (String?, Int?) {
        func pct(_ key: String) -> Int? {
            guard d.responds(to: NSSelectorFromString(key)),
                  let n = d.value(forKey: key) as? NSNumber, (1...100).contains(n.intValue) else { return nil }
            return n.intValue
        }
        let left = pct("batteryPercentLeft"), right = pct("batteryPercentRight")
        let caseLevel = pct("batteryPercentCase"), single = pct("batteryPercentSingle")

        if left != nil || right != nil {
            var parts: [String] = []
            if let left, let right, left == right {
                parts.append("\(left)%")
            } else {
                if let left { parts.append("L \(left)%") }
                if let right { parts.append("R \(right)%") }
            }
            if let caseLevel { parts.append("Case \(caseLevel)%") }
            return (parts.joined(separator: "  "), [left, right].compactMap { $0 }.min())
        }
        if let single = single ?? hid { return ("\(single)%", single) }
        return (nil, nil)
    }

    /// Mice/keyboards/trackpads report BatteryPercent on their HID service; keyed by product name.
    private static func hidBatteryLevels() -> [String: Int] {
        var result: [String: Int] = [:]
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"),
                                           &iterator) == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func prop(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if let name = prop("Product") as? String, let pct = (prop("BatteryPercent") as? NSNumber)?.intValue, pct > 0 {
                result[name] = pct
            }
        }
        return result
    }

    // MARK: Icons

    private static func symbol(for d: IOBluetoothDevice) -> String {
        let name = (d.name ?? "").lowercased()
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("beats") { return "beats.headphones" }

        let major = d.deviceClassMajor
        let minor = d.deviceClassMinor
        switch major {
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio):
            return name.contains("speaker") ? "hifispeaker.fill" : "headphones"
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorPeripheral):
            if name.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }
            if minor & 0x10 != 0 { return "keyboard" }                 // keyboard bit
            if minor & 0x20 != 0 || name.contains("mouse") { return "computermouse.fill" }  // pointing bit
            if minor & 0x0F == 0x01 || minor & 0x0F == 0x02 { return "gamecontroller.fill" } // joystick / gamepad
            if name.contains("controller") || name.contains("joy-con") { return "gamecontroller.fill" }
            return "keyboard"
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorPhone):
            return "iphone"
        case BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorComputer):
            return "laptopcomputer"
        default:
            if name.contains("controller") { return "gamecontroller.fill" }
            return "dot.radiowaves.left.and.right"
        }
    }
}
