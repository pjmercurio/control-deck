import AppKit
import Darwin
import IOKit

/// CPU usage: overall user/system history, per-core load, load average, and top apps.
/// Samples every second; the cheap per-core sample always runs (so the chart is already
/// populated when the panel opens), but results are only *published* while the panel is visible,
/// and the per-process scan only runs then.
final class CPUMonitor: ObservableObject {
    struct Sample: Identifiable {
        let id: Int
        let user: Double     // 0…1 of total CPU capacity
        let system: Double
    }

    struct AppUsage: Identifiable {
        let id: String       // bundle ID or process name
        let name: String
        let icon: NSImage?
        let percent: Double  // Activity Monitor style: 100% = one full core
    }

    struct GPUSample: Identifiable {
        let id: Int
        let device: Double    // 0…1, overall GPU busy
        let renderer: Double  // fragment/compute
        let tiler: Double     // geometry
    }

    @Published private(set) var gpuHistory: [GPUSample] = []
    @Published private(set) var gpuMemoryInUse: Int64?
    @Published private(set) var gpuName: String?
    @Published private(set) var gpuCoreCount: Int?
    var currentGPU: GPUSample? { gpuHistory.last }

    @Published private(set) var history: [Sample] = []
    @Published private(set) var cores: [Double] = []
    @Published private(set) var efficiencyCoreCount = 0
    @Published private(set) var loadAverage: [Double] = [0, 0, 0]
    @Published private(set) var topApps: [AppUsage] = []

    var current: Sample? { history.last }

    var isVisible = false {
        didSet {
            guard isVisible != oldValue, isVisible else { return }
            publish()
            scanProcesses()
        }
    }
    var wantsProcesses = true   // false while the section is collapsed

    static let historyLength = 60

    private var timer: Timer?
    private var tick = 0
    private var previousTicks: [[UInt32]] = []
    private var buffer: [Sample] = []
    private var gpuBuffer: [GPUSample] = []
    private var latestGPUMemory: Int64?
    private var latestCores: [Double] = []
    private var previousProcessTimes: [pid_t: UInt64] = [:]
    private var lastProcessScan = Date()
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    init() {
        efficiencyCoreCount = Self.sysctlInt("hw.perflevel1.logicalcpu") ?? 0
        sampleCores()
        sampleGPU()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.step() }
    }

    deinit { timer?.invalidate() }

    private func step() {
        sampleCores()
        sampleGPU()
        tick += 1
        if isVisible {
            publish()
            if wantsProcesses && tick % 2 == 0 { scanProcesses() }   // every 2 s
        }
    }

    private func publish() {
        history = buffer
        cores = latestCores
        gpuHistory = gpuBuffer
        gpuMemoryInUse = latestGPUMemory
        var avg = [Double](repeating: 0, count: 3)
        if getloadavg(&avg, 3) == 3 { loadAverage = avg }
    }

    // MARK: Per-core ticks

    private func sampleCores() {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let states = Int(CPU_STATE_MAX)
        var ticks: [[UInt32]] = []
        for cpu in 0..<Int(cpuCount) {
            ticks.append((0..<states).map { UInt32(bitPattern: info[cpu * states + $0]) })
        }
        defer { previousTicks = ticks }
        guard previousTicks.count == ticks.count else { return }

        var perCore: [Double] = []
        var totalUser: UInt64 = 0, totalSystem: UInt64 = 0, totalAll: UInt64 = 0
        for (now, before) in zip(ticks, previousTicks) {
            // Counters are 32-bit and wrap; &- gives the correct delta across a wrap.
            let user = UInt64(now[Int(CPU_STATE_USER)] &- before[Int(CPU_STATE_USER)])
                     + UInt64(now[Int(CPU_STATE_NICE)] &- before[Int(CPU_STATE_NICE)])
            let system = UInt64(now[Int(CPU_STATE_SYSTEM)] &- before[Int(CPU_STATE_SYSTEM)])
            let idle = UInt64(now[Int(CPU_STATE_IDLE)] &- before[Int(CPU_STATE_IDLE)])
            let all = user + system + idle
            perCore.append(all > 0 ? Double(user + system) / Double(all) : 0)
            totalUser += user
            totalSystem += system
            totalAll += all
        }
        latestCores = perCore
        guard totalAll > 0 else { return }
        buffer.append(Sample(id: (buffer.last?.id ?? 0) + 1,
                             user: Double(totalUser) / Double(totalAll),
                             system: Double(totalSystem) / Double(totalAll)))
        if buffer.count > Self.historyLength { buffer.removeFirst(buffer.count - Self.historyLength) }
    }

    // MARK: GPU (IOAccelerator PerformanceStatistics)

    private func sampleGPU() {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  let stats = dict["PerformanceStatistics"] as? [String: Any],
                  let device = (stats["Device Utilization %"] as? NSNumber)?.doubleValue else { continue }

            let renderer = (stats["Renderer Utilization %"] as? NSNumber)?.doubleValue ?? 0
            let tiler = (stats["Tiler Utilization %"] as? NSNumber)?.doubleValue ?? 0
            latestGPUMemory = (stats["In use system memory"] as? NSNumber)?.int64Value
            if gpuName == nil { gpuName = dict["model"] as? String }
            if gpuCoreCount == nil { gpuCoreCount = (dict["gpu-core-count"] as? NSNumber)?.intValue }

            gpuBuffer.append(GPUSample(id: (gpuBuffer.last?.id ?? 0) + 1,
                                       device: device / 100, renderer: renderer / 100, tiler: tiler / 100))
            if gpuBuffer.count > Self.historyLength { gpuBuffer.removeFirst(gpuBuffer.count - Self.historyLength) }
            return   // first accelerator with stats is the integrated GPU
        }
    }

    // MARK: Top apps

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsiblePID: ResponsibleFn? = {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(p, to: ResponsibleFn.self)
    }()

    private func scanProcesses() {
        let now = Date()
        let elapsedNs = now.timeIntervalSince(lastProcessScan) * 1e9
        lastProcessScan = now

        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        guard count > 0 else { return }

        var times: [pid_t: UInt64] = [:]
        var byOwner: [pid_t: Double] = [:]
        let infoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        for pid in pids.prefix(count) where pid > 0 {
            var task = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, infoSize) == infoSize else { continue }
            // pti_total_* are in Mach absolute-time units on Apple Silicon; convert to ns.
            let ticks = task.pti_total_user + task.pti_total_system
            let ns = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
            times[pid] = ns
            guard let before = previousProcessTimes[pid], ns >= before, elapsedNs > 0 else { continue }
            let percent = Double(ns - before) / elapsedNs * 100
            guard percent > 0.05 else { continue }
            let owner = Self.responsiblePID?(pid) ?? pid
            byOwner[owner > 0 ? owner : pid, default: 0] += percent
        }
        previousProcessTimes = times

        var merged: [String: AppUsage] = [:]
        for (pid, percent) in byOwner {
            let app = NSRunningApplication(processIdentifier: pid)
            let name = app?.localizedName ?? Self.processName(pid) ?? "pid \(pid)"
            let key = app?.bundleIdentifier ?? name
            let existing = merged[key]?.percent ?? 0
            merged[key] = AppUsage(id: key, name: name, icon: app?.icon, percent: existing + percent)
        }
        let top = Array(merged.values.sorted { $0.percent > $1.percent }.prefix(5))
        topApps = top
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
}
