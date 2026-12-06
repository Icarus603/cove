//
//  SystemReader.swift
//  boringNotch
//
//  One reading of the machine: CPU ticks, memory pages, GPU load, the power controller, the disk and the network counters. All of it
//  comes from public interfaces (Mach, sysctl, IOKit) that need no permission and no helper. A reading is cheap, a millisecond or
//  two; the store takes one a second while the System tab is showing.
//

import CoreWLAN
import Darwin
import Foundation
import IOKit

struct NetCounters: Equatable { var rx: UInt32; var tx: UInt32 }

struct RawSample: Sendable {
    var time: Date
    var cpu: [CoreTicks]
    var pages: MemoryPages?
    var memoryTotal: UInt64
    var swapUsed: UInt64
    var pressureLevel: Int
    var gpuUtilization: Double?
    var gpuMemory: UInt64?
    var gpuRenderer: Double?
    var gpuTiler: Double?
    var power: PowerReading?
    var diskTotal: UInt64?
    var diskAvailable: UInt64?
    var diskRead: UInt64
    var diskWritten: UInt64
    var net: [String: NetCounters]
    var loadAverage: Double?
    var wifiSignal: Int?
    var wifiRate: Double?
    var processes: [Int32: UInt64] = [:]
}

enum SystemReader {
    static func read() -> RawSample {
        let gpu = gpuLoad()
        let disk = diskCapacity()
        let io = diskCounters()
        let wifi = wifiLink()
        return RawSample(time: Date(), cpu: cpuTicks(), pages: memoryPages(), memoryTotal: ProcessInfo.processInfo.physicalMemory,
                         swapUsed: swapUsed(), pressureLevel: pressureLevel(), gpuUtilization: gpu?.utilization, gpuMemory: gpu?.memory,
                         gpuRenderer: gpu?.renderer, gpuTiler: gpu?.tiler,
                         power: power(), diskTotal: disk?.total, diskAvailable: disk?.available,
                         diskRead: io.read, diskWritten: io.written, net: netCounters(),
                         loadAverage: loadAverage(), wifiSignal: wifi?.signal, wifiRate: wifi?.rate, processes: processTimes())
    }

    // MARK: Chip

    /// "Apple M4", and how many performance and efficiency cores it has (0 when the Mac does not say).
    static func chip() -> (name: String, performance: Int, efficiency: Int) {
        (sysctlString("machdep.cpu.brand_string") ?? "", sysctlInt("hw.perflevel0.logicalcpu") ?? 0, sysctlInt("hw.perflevel1.logicalcpu") ?? 0)
    }

    // MARK: CPU

    static func cpuTicks() -> [CoreTicks] {
        var cores: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cores, &info, &infoCount) == KERN_SUCCESS, let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(cores)).map { core in
            let base = core * stride
            func tick(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[base + Int(state)]) }
            return CoreTicks(user: tick(CPU_STATE_USER), system: tick(CPU_STATE_SYSTEM), idle: tick(CPU_STATE_IDLE), nice: tick(CPU_STATE_NICE))
        }
    }

    // MARK: Memory

    static func memoryPages() -> MemoryPages? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return MemoryPages(pageSize: UInt64(sysconf(_SC_PAGESIZE)), internalPages: UInt64(stats.internal_page_count),
                           externalPages: UInt64(stats.external_page_count), purgeable: UInt64(stats.purgeable_count),
                           wired: UInt64(stats.wire_count), compressed: UInt64(stats.compressor_page_count))
    }

    static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? usage.xsu_used : 0
    }

    static func pressureLevel() -> Int { sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1 }

    // MARK: GPU

    static func gpuLoad() -> (utilization: Double, memory: UInt64?, renderer: Double?, tiler: Double?)? {
        var best: (Double, UInt64?, Double?, Double?)?
        forEachService(matching: "IOAccelerator") { entry in
            guard let stats = property(entry, "PerformanceStatistics") as? [String: Any],
                  let load = (stats["Device Utilization %"] as? NSNumber)?.doubleValue else { return }
            func share(_ key: String) -> Double? { (stats[key] as? NSNumber).map { min(max($0.doubleValue / 100, 0), 1) } }
            if load >= (best?.0 ?? -1) {
                best = (load, (stats["In use system memory"] as? NSNumber)?.uint64Value, share("Renderer Utilization %"), share("Tiler Utilization %"))
            }
        }
        return best.map { (min(max($0.0 / 100, 0), 1), $0.1, $0.2, $0.3) }
    }

    // MARK: Load, Wi-Fi, processes

    /// The one-minute load average: how many threads, on average, were running or waiting to run.
    static func loadAverage() -> Double? {
        var loads = [Double](repeating: 0, count: 3)
        return getloadavg(&loads, 3) >= 1 ? loads[0] : nil
    }

    /// The Wi-Fi signal (dBm) and link rate (Mbps). Neither needs Location access; only the network's name would.
    static func wifiLink() -> (signal: Int, rate: Double)? {
        guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else { return nil }
        let signal = interface.rssiValue()
        return signal == 0 ? nil : (signal, interface.transmitRate())
    }

    /// Every process's CPU time so far, in nanoseconds. On Apple silicon the kernel counts in Mach ticks, hence the timebase.
    static func processTimes() -> [Int32: UInt64] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [:] }
        var pids = [Int32](repeating: 0, count: Int(estimate) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard found > 0 else { return [:] }
        var timebase = mach_timebase_info()
        mach_timebase_info(&timebase)
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        var result: [Int32: UInt64] = [:]
        for pid in pids.prefix(Int(found)) where pid > 0 {
            var info = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            result[pid] = (info.pti_total_user &+ info.pti_total_system) * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
        }
        return result
    }

    // MARK: Power

    static func power() -> PowerReading? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = properties?.takeRetainedValue() as? [String: Any] else { return nil }
        return PowerMath.parse(dictionary)
    }

    // MARK: Disk

    static func diskCapacity() -> (total: UInt64, available: UInt64)? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return (UInt64(max(total, 0)), UInt64(max(available, 0)))
    }

    /// Bytes read and written since boot, summed over every block storage driver.
    static func diskCounters() -> (read: UInt64, written: UInt64) {
        var read: UInt64 = 0, written: UInt64 = 0
        forEachService(matching: "IOBlockStorageDriver") { entry in
            guard let stats = property(entry, "Statistics") as? [String: Any] else { return }
            read &+= (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written &+= (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return (read, written)
    }

    // MARK: Network

    /// Byte counters of the Ethernet and Wi-Fi interfaces that are up. Tunnels and bridges ride on these and would count twice.
    static func netCounters() -> [String: NetCounters] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [:] }
        defer { freeifaddrs(list) }
        var result: [String: NetCounters] = [:]
        var cursor = list
        while let current = cursor {
            let entry = current.pointee
            cursor = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK), let data = entry.ifa_data else { continue }
            let name = String(cString: entry.ifa_name)
            let flags = Int32(bitPattern: entry.ifa_flags)
            guard name.hasPrefix("en"), flags & IFF_UP != 0, flags & IFF_RUNNING != 0 else { continue }
            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            result[name] = NetCounters(rx: counters.ifi_ibytes, tx: counters.ifi_obytes)
        }
        return result
    }

    // MARK: Helpers

    private static func forEachService(matching name: String, _ body: (io_registry_entry_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching(name), IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            body(entry)
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
