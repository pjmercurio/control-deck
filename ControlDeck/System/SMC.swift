import Foundation
import IOKit

/// Minimal read-only client for the System Management Controller (AppleSMC user client).
/// Used for fan speeds and for temperature sensors the HID event system doesn't expose (e.g. GPU on M5).
final class SMC {
    static let shared = SMC()

    /// Mirrors the kernel's SMCKeyData_t (80 bytes). Field order and padding must match exactly.
    private struct KeyData {
        var key: UInt32 = 0
        var vers = (UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt16(0))
        var pLimit = (UInt16(0), UInt16(0), UInt32(0), UInt32(0), UInt32(0))
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var padding = (UInt8(0), UInt8(0), UInt8(0))
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private enum Command: UInt8 {
        case readBytes = 5
        case keyFromIndex = 8
        case keyInfo = 9
    }

    private static let handleYPCEvent: UInt32 = 2

    private var connection: io_connect_t = 0
    private var infoCache: [UInt32: (size: UInt32, type: UInt32)] = [:]

    var isAvailable: Bool { connection != 0 }

    private init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &connection) != KERN_SUCCESS { connection = 0 }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    // MARK: Reading

    /// A key's value as a Double, for the numeric types fans and sensors use. Nil if missing or unreadable.
    func number(_ key: String) -> Double? {
        guard let (type, bytes) = read(Self.code(key)) else { return nil }
        switch Self.string(type) {
        case "flt " where bytes.count == 4:
            return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case "fpe2" where bytes.count == 2:
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case "ui8 " where bytes.count >= 1:
            return Double(bytes[0])
        case "ui16" where bytes.count == 2, "ui32" where bytes.count == 4:
            return Double(bytes.reduce(0) { $0 << 8 | UInt64($1) })
        default:
            return nil
        }
    }

    /// Every key name the SMC reports. Slow-ish (thousands of calls): call once and cache.
    func allKeys() -> [String] {
        guard let count = number("#KEY").map(Int.init) else { return [] }
        var keys: [String] = []
        keys.reserveCapacity(count)
        for index in 0..<count {
            var input = KeyData()
            input.command = Command.keyFromIndex.rawValue
            input.data32 = UInt32(index)
            if let output = call(&input) { keys.append(Self.string(output.key)) }
        }
        return keys
    }

    // MARK: Private

    private func read(_ key: UInt32) -> (type: UInt32, bytes: [UInt8])? {
        guard connection != 0 else { return nil }
        let info: (size: UInt32, type: UInt32)
        if let cached = infoCache[key] {
            info = cached
        } else {
            var input = KeyData()
            input.key = key
            input.command = Command.keyInfo.rawValue
            guard let output = call(&input) else { return nil }
            info = (output.dataSize, output.dataType)
            infoCache[key] = info
        }
        guard info.size > 0, info.size <= 32 else { return nil }

        var input = KeyData()
        input.key = key
        input.dataSize = info.size
        input.command = Command.readBytes.rawValue
        guard var output = call(&input) else { return nil }
        let bytes = withUnsafeBytes(of: &output.bytes) { Array($0.prefix(Int(info.size))) }
        return (info.type, bytes)
    }

    private func call(_ input: inout KeyData) -> KeyData? {
        var output = KeyData()
        var size = MemoryLayout<KeyData>.stride
        let status = IOConnectCallStructMethod(connection, Self.handleYPCEvent,
                                               &input, MemoryLayout<KeyData>.stride, &output, &size)
        return status == KERN_SUCCESS && output.result == 0 ? output : nil
    }

    private static func code(_ key: String) -> UInt32 {
        key.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func string(_ code: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "????"
    }
}
