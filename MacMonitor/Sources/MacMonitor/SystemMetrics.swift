import Darwin
import Foundation
import IOKit

// MARK: - Modelos

/// Nível de pressão de memória reportado pelo kernel
/// (`kern.memorystatus_vm_pressure_level`).
enum MemoryPressure: Int, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4

    var label: String {
        switch self {
        case .normal: return "normal"
        case .warning: return "alerta"
        case .critical: return "crítica"
        }
    }
}

/// Amostra instantânea da máquina (CPU, memória, disco).
struct SystemSample: Identifiable, Sendable, Equatable {
    let id = UUID()
    var timestamp: Date

    /// Uso total de CPU (0...100), somando todos os núcleos.
    var cpuPercent: Double
    var cpuUserPercent: Double
    var cpuSystemPercent: Double
    /// Uso por núcleo (0...100), na ordem do kernel.
    var perCorePercent: [Double]

    /// Memória em uso, como na Monitor de Atividade:
    /// app (internal - purgeable) + wired + comprimida.
    var memoryUsedBytes: UInt64
    var memoryTotalBytes: UInt64
    var memoryAppBytes: UInt64
    var memoryWiredBytes: UInt64
    var memoryCompressedBytes: UInt64
    var swapUsedBytes: UInt64
    var memoryPressure: MemoryPressure

    /// Volume de inicialização (`/`).
    var diskUsedBytes: UInt64
    var diskTotalBytes: UInt64
    /// Vazão de leitura/escrita somando todos os discos (bytes/s).
    var diskReadBytesPerSecond: Double
    var diskWriteBytesPerSecond: Double

    var memoryUsedPercent: Double {
        memoryTotalBytes > 0 ? Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100 : 0
    }

    var diskUsedPercent: Double {
        diskTotalBytes > 0 ? Double(diskUsedBytes) / Double(diskTotalBytes) * 100 : 0
    }
}

/// Média de um minuto de amostras, como persistida em `system_metrics`.
struct SystemMetric: Identifiable, Sendable, Equatable {
    var id: Int64
    /// Início do minuto agregado.
    var timestamp: Date
    var cpuAvg: Double
    var cpuMax: Double
    var memoryUsedPercentAvg: Double
    var memoryUsedBytesAvg: Double
    var swapUsedBytesAvg: Double
    var diskUsedPercent: Double
    var diskReadMBsAvg: Double
    var diskWriteMBsAvg: Double
}

// MARK: - Amostrador

/// Coleta as métricas da máquina. É um `actor` para que as chamadas de
/// sistema (Mach, sysctl, IOKit) rodem fora da thread principal e porque
/// mantém a base dos deltas (ticks de CPU e contadores de disco).
actor SystemSampler {
    private struct CoreTicks {
        var user: UInt32
        var system: UInt32
        var idle: UInt32
        var nice: UInt32
    }

    private var previousTicks: [CoreTicks]?
    private var previousDisk: (read: UInt64, write: UInt64, uptime: TimeInterval)?

    /// O uso de espaço muda devagar; consultar o volume a cada ~10 s basta.
    private var cachedDiskUsage: (used: UInt64, total: UInt64, date: Date)?
    private static let diskUsageRefresh: TimeInterval = 10

    /// Lê uma amostra. O uso de CPU e a vazão de disco são deltas desde a
    /// chamada anterior, então a primeira amostra devolve 0 nesses campos.
    func sample() -> SystemSample {
        let now = Date()
        let cpu = sampleCPU()
        let memory = Self.readMemory()
        let disk = sampleDiskUsage(now: now)
        let io = sampleDiskIO()

        return SystemSample(
            timestamp: now,
            cpuPercent: cpu.total,
            cpuUserPercent: cpu.user,
            cpuSystemPercent: cpu.system,
            perCorePercent: cpu.perCore,
            memoryUsedBytes: memory.used,
            memoryTotalBytes: memory.total,
            memoryAppBytes: memory.app,
            memoryWiredBytes: memory.wired,
            memoryCompressedBytes: memory.compressed,
            swapUsedBytes: memory.swapUsed,
            memoryPressure: memory.pressure,
            diskUsedBytes: disk.used,
            diskTotalBytes: disk.total,
            diskReadBytesPerSecond: io.read,
            diskWriteBytesPerSecond: io.write
        )
    }

    // MARK: CPU

    private func sampleCPU() -> (total: Double, user: Double, system: Double, perCore: [Double]) {
        guard let current = Self.readCPUTicks() else { return (0, 0, 0, []) }
        defer { previousTicks = current }
        guard let previous = previousTicks, previous.count == current.count else {
            return (0, 0, 0, Array(repeating: 0, count: current.count))
        }

        var totalBusy = 0.0, totalAll = 0.0, totalUser = 0.0, totalSystem = 0.0
        var perCore: [Double] = []
        for (new, old) in zip(current, previous) {
            // Contadores de 32 bits que podem dar a volta: subtração com wrap.
            let user = Double(new.user &- old.user)
            let system = Double(new.system &- old.system)
            let idle = Double(new.idle &- old.idle)
            let nice = Double(new.nice &- old.nice)
            let busy = user + system + nice
            let all = busy + idle
            perCore.append(all > 0 ? busy / all * 100 : 0)
            totalBusy += busy
            totalAll += all
            totalUser += user + nice
            totalSystem += system
        }
        guard totalAll > 0 else { return (0, 0, 0, perCore) }
        return (
            totalBusy / totalAll * 100,
            totalUser / totalAll * 100,
            totalSystem / totalAll * 100,
            perCore
        )
    }

    private static func readCPUTicks() -> [CoreTicks]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(
            mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount
        )
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: info)),
                vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            )
        }

        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(cpuCount)).map { core in
            let base = core * stride
            return CoreTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            )
        }
    }

    // MARK: Memória

    private struct MemoryReading {
        var used: UInt64
        var total: UInt64
        var app: UInt64
        var wired: UInt64
        var compressed: UInt64
        var swapUsed: UInt64
        var pressure: MemoryPressure
    }

    private static func readMemory() -> MemoryReading {
        let total = ProcessInfo.processInfo.physicalMemory

        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        var app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0
        if result == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            let internalPages = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
            wired = UInt64(stats.wire_count) * page
            compressed = UInt64(stats.compressor_page_count) * page
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapUsed: UInt64 = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0
            ? swap.xsu_used
            : 0

        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)

        return MemoryReading(
            used: min(app + wired + compressed, total),
            total: total,
            app: app,
            wired: wired,
            compressed: compressed,
            swapUsed: swapUsed,
            pressure: MemoryPressure(rawValue: Int(level)) ?? .normal
        )
    }

    // MARK: Disco

    private func sampleDiskUsage(now: Date) -> (used: UInt64, total: UInt64) {
        if let cached = cachedDiskUsage, now.timeIntervalSince(cached.date) < Self.diskUsageRefresh {
            return (cached.used, cached.total)
        }
        var used: UInt64 = 0, total: UInt64 = 0
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
           let totalCapacity = values.volumeTotalCapacity,
           let available = values.volumeAvailableCapacityForImportantUsage {
            total = UInt64(max(totalCapacity, 0))
            used = total > UInt64(max(available, 0)) ? total - UInt64(max(available, 0)) : 0
        }
        cachedDiskUsage = (used, total, now)
        return (used, total)
    }

    private func sampleDiskIO() -> (read: Double, write: Double) {
        guard let counters = Self.readDiskCounters() else { return (0, 0) }
        let uptime = ProcessInfo.processInfo.systemUptime
        defer { previousDisk = (counters.read, counters.write, uptime) }
        guard let previous = previousDisk else { return (0, 0) }

        let elapsed = uptime - previous.uptime
        guard elapsed > 0.2 else { return (0, 0) }
        // Contador menor que o anterior (disco removido): descarta a amostra.
        let read = counters.read >= previous.read ? counters.read - previous.read : 0
        let write = counters.write >= previous.write ? counters.write - previous.write : 0
        return (Double(read) / elapsed, Double(write) / elapsed)
    }

    /// Soma os bytes lidos/escritos de todos os `IOBlockStorageDriver`
    /// (discos internos e externos) desde o boot.
    private static func readDiskCounters() -> (read: UInt64, write: UInt64)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0, write: UInt64 = 0
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            var properties: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dictionary = properties?.takeRetainedValue() as? [String: Any],
               let statistics = dictionary["Statistics"] as? [String: Any] {
                read += (statistics["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                write += (statistics["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return (read, write)
    }
}
