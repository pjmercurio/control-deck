import Foundation
import IOKit

/// DDC/CI to an external monitor on Apple Silicon, via the private IOAVService I²C calls in IOKit
/// (same approach as MonitorControl / m1ddc). All calls block — run them off the main thread.
final class DDCService {
    private typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> UnsafeMutableRawPointer?
    private typealias ReadFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias WriteFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32, UnsafeRawPointer, UInt32) -> IOReturn

    private static let createFn = PrivateAPI.symbol(PrivateAPI.ioKit, "IOAVServiceCreateWithService", as: CreateFn.self)
    private static let readFn = PrivateAPI.symbol(PrivateAPI.ioKit, "IOAVServiceReadI2C", as: ReadFn.self)
    private static let writeFn = PrivateAPI.symbol(PrivateAPI.ioKit, "IOAVServiceWriteI2C", as: WriteFn.self)

    private static let chipAddress: UInt32 = 0x37   // DDC/CI 7-bit address
    private static let dataAddress: UInt32 = 0x51   // host "source" address

    static let brightnessVCP: UInt8 = 0x10

    private let service: UnsafeMutableRawPointer  // retained IOAVServiceRef; lives for the app's lifetime

    private init(service: UnsafeMutableRawPointer) {
        self.service = service
    }

    /// Every external DCPAVServiceProxy in the IORegistry (one per external display port in use).
    static func externalServices() -> [DDCService] {
        guard let createFn else { return [] }
        var iterator = io_iterator_t()
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard IORegistryEntryCreateIterator(root, kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var services: [DDCService] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var nameBuffer = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &nameBuffer)
            let name = nameBuffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            guard name == "DCPAVServiceProxy" else { continue }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            guard location == "External", let svc = createFn(kCFAllocatorDefault, entry) else { continue }
            services.append(DDCService(service: svc))
        }
        return services
    }

    /// Get VCP feature value. Returns nil if the monitor doesn't answer.
    func read(vcp: UInt8) -> (current: UInt16, max: UInt16)? {
        guard let writeFn = Self.writeFn, let readFn = Self.readFn else { return nil }
        var packet: [UInt8] = [0x82, 0x01, vcp, 0]
        packet[3] = packet[0..<3].reduce(UInt8(0x6E)) { $0 ^ $1 }

        for _ in 0..<3 {
            usleep(10_000)
            guard writeFn(service, Self.chipAddress, Self.dataAddress, packet, UInt32(packet.count)) == kIOReturnSuccess else { continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 12)
            guard readFn(service, Self.chipAddress, Self.dataAddress, &reply, UInt32(reply.count)) == kIOReturnSuccess else { continue }
            // [0x6E, 0x88, 0x02 (VCP reply), result, vcp, type, maxHi, maxLo, curHi, curLo, checksum]
            guard reply[2] == 0x02, reply[3] == 0x00, reply[4] == vcp else { continue }
            let max = UInt16(reply[6]) << 8 | UInt16(reply[7])
            let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
            return (current, max)
        }
        return nil
    }

    /// Set VCP feature value. Sent twice; many monitors drop the occasional packet.
    @discardableResult
    func write(vcp: UInt8, value: UInt16) -> Bool {
        guard let writeFn = Self.writeFn else { return false }
        var packet: [UInt8] = [0x84, 0x03, vcp, UInt8(value >> 8), UInt8(value & 0xFF), 0]
        packet[5] = packet[0..<5].reduce(UInt8(0x6E ^ 0x51)) { $0 ^ $1 }

        var ok = false
        for _ in 0..<2 {
            usleep(10_000)
            if writeFn(service, Self.chipAddress, Self.dataAddress, packet, UInt32(packet.count)) == kIOReturnSuccess {
                ok = true
            }
        }
        return ok
    }
}
