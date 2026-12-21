import AppKit
import Darwin

/// Memory usage in Activity Monitor's terms: app / wired / compressed / cached, pressure, swap,
/// and the apps using the most memory. Samples every 2 s while the panel is open; the pressure
/// history keeps sampling (cheaply) while closed so the chart is already filled when it opens.
final class MemoryMonitor: ObservableObject {
    struct Snapshot: Equatable {
        var total: UInt64 = 0
        var app: UInt64 = 0          // anonymous memory minus purgeable
        var wired: UInt64 = 0
        var compressed: UInt64 = 0   // physical memory the compressor occupies
        var cached: UInt64 = 0       // file-backed + purgeable; reclaimable
        var swapUsed: UInt64 = 0
        var swapTotal: UInt64 = 0

        /// "Memory Used" in Activity Monitor.
        var used: UInt64 { app + wired + compressed }
    }

    enum Pressure: Int {
        case normal = 1, warning = 2, critical = 4
        var title: String {
            switch self {
            case .normal:   return "Normal"
            case .warning:  return "Warning"
            case .critical: return "Critical"
            }
        }
    }

    struct PressureSample: Identifiable {
        let id: Int
        let percent: Double   // 0…1
        let level: Pressure
    }

    struct AppMemory: Identifiable {
        let id: String
        let name: String
        let icon: NSImage?
        let bytes: UInt64
    }

    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var pressure: Pressure = .normal
    @Published private(set) var history: [PressureSample] = []
    @Published private(set) var topApps: [AppMemory] = []

    var currentPressure: Double { history.last?.percent ?? 0 }

    var isVisible = false {
        didSet {
            guard isVisible != oldValue, isVisible else { return }
            sample()
            publish()
            if wantsProcesses { scanProcesses() }
        }
    }
    var wantsProcesses = true   // false while the section or its app list is collapsed

    static let historyLength = 60   // samples, 2 s apart

    private var timer: Timer?
    private var tick = 0
    private var latest = Snapshot()
    private var latestPressure: Pressure = .normal
    private var buffer: [PressureSample] = []
    private let pageSize = UInt64(vm_kernel_page_size)

    init() {
        latest.total = Self.sysctlUInt64("hw.memsize") ?? 0
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.step() }
    }

    deinit { timer?.invalidate() }

    private func step() {
        sample()
        tick += 1
        if isVisible {
            publish()
            if wantsProcesses && tick % 2 == 0 { scanProcesses() }   // every 4 s
        }
    }

    private func publish() {
        if snapshot != latest { snapshot = latest }
        if pressure != latestPressure { pressure = latestPressure }
        history = buffer
    }

    // MARK: Sampling

    private func sample() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let purgeable = UInt64(stats.purgeable_count)
            latest.app = (UInt64(stats.internal_page_count) - min(purgeable, UInt64(stats.internal_page_count))) * pageSize
            latest.wired = UInt64(stats.wire_count) * pageSize
            latest.compressed = UInt64(stats.compressor_page_count) * pageSize
            latest.cached = (UInt64(stats.external_page_count) + purgeable) * pageSize
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            latest.swapUsed = swap.xsu_used
            latest.swapTotal = swap.xsu_total
        }

        // kern.memorystatus_level is the percentage of memory still available to the system;
        // Activity Monitor's pressure graph is its complement.
        let level = Self.sysctlInt("kern.memorystatus_level").map { Double($0) / 100 } ?? 1
        latestPressure = Self.sysctlInt("kern.memorystatus_vm_pressure_level").flatMap(Pressure.init) ?? .normal
        buffer.append(PressureSample(id: (buffer.last?.id ?? 0) + 1,
                                     percent: max(0, min(1, 1 - level)), level: latestPressure))
        if buffer.count > Self.historyLength { buffer.removeFirst(buffer.count - Self.historyLength) }
    }

    // MARK: Top apps

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsiblePID: ResponsibleFn? = {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(p, to: ResponsibleFn.self)
    }()

    /// Physical footprint (what Activity Monitor's Memory column shows), summed per responsible app.
    /// Only the user's own processes are readable without privileges, which covers the apps that matter here.
    private func scanProcesses() {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        guard count > 0 else { return }

        var byOwner: [pid_t: UInt64] = [:]
        for pid in pids.prefix(count) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) == 0
                }
            }
            guard ok, info.ri_phys_footprint > 0 else { continue }
            let owner = Self.responsiblePID?(pid) ?? pid
            byOwner[owner > 0 ? owner : pid, default: 0] += info.ri_phys_footprint
        }

        var merged: [String: AppMemory] = [:]
        for (pid, bytes) in byOwner {
            let app = NSRunningApplication(processIdentifier: pid)
            let name = app?.localizedName ?? Self.processName(pid) ?? "pid \(pid)"
            let key = app?.bundleIdentifier ?? name
            let existing = merged[key]?.bytes ?? 0
            merged[key] = AppMemory(id: key, name: name, icon: app?.icon, bytes: existing + bytes)
        }
        topApps = Array(merged.values.sorted { $0.bytes > $1.bytes }.prefix(5))
    }

    private static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }
}
