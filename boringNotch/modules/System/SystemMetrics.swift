//
//  SystemMetrics.swift
//  boringNotch
//
//  The arithmetic behind the System tab: CPU load from tick counters, memory the way Activity Monitor counts it, the power
//  reading, counter deltas and the text for all of it. Foundation only, so scripts/test-system.sh can compile it on its own.
//

import Foundation

// MARK: CPU

struct CoreTicks: Equatable {
    var user: UInt32, system: UInt32, idle: UInt32, nice: UInt32
}

struct CPUUsage: Equatable {
    /// Shares of all cores' time between two readings, 0…1. `total = user + system`.
    var total: Double, user: Double, system: Double
    var coreCount: Int
}

enum CPUMath {
    /// Load between two readings of every core's tick counters. `nil` when there is nothing to compare. The counters are 32 bits and
    /// wrap around, so the differences are taken modulo 2³².
    static func usage(previous: [CoreTicks], current: [CoreTicks]) -> CPUUsage? {
        guard !previous.isEmpty, previous.count == current.count else { return nil }
        var user = 0.0, system = 0.0, idle = 0.0, nice = 0.0
        for (p, c) in zip(previous, current) {
            user += Double(c.user &- p.user); system += Double(c.system &- p.system)
            idle += Double(c.idle &- p.idle); nice += Double(c.nice &- p.nice)
        }
        let all = user + system + idle + nice
        guard all > 0 else { return nil }
        return CPUUsage(total: (user + system + nice) / all, user: (user + nice) / all, system: system / all, coreCount: current.count)
    }
}

// MARK: Memory

struct MemoryPages: Equatable {
    var pageSize: UInt64
    var internalPages: UInt64, externalPages: UInt64, purgeable: UInt64, wired: UInt64, compressed: UInt64
}

struct MemoryUsage: Equatable {
    enum Pressure: Equatable { case normal, warning, critical }

    var total: UInt64
    /// What Activity Monitor calls Memory Used: app memory + wired + compressed.
    var used: UInt64, app: UInt64, wired: UInt64, compressed: UInt64
    /// Cached Files in Activity Monitor: file-backed pages plus purgeable ones, memory that is handed back when something needs it.
    var cached: UInt64
    var swapUsed: UInt64
    var pressure: Pressure

    var usedFraction: Double { total > 0 ? min(Double(used) / Double(total), 1) : 0 }
}

enum MemoryMath {
    static func usage(pages: MemoryPages, total: UInt64, swapUsed: UInt64, pressureLevel: Int) -> MemoryUsage {
        let size = pages.pageSize
        let app = (pages.internalPages > pages.purgeable ? pages.internalPages - pages.purgeable : 0) * size
        let wired = pages.wired * size, compressed = pages.compressed * size
        // The kernel's pressure level is 1 (normal), 2 (warning) or 4 (critical).
        let pressure: MemoryUsage.Pressure = pressureLevel >= 4 ? .critical : pressureLevel >= 2 ? .warning : .normal
        return MemoryUsage(total: total, used: min(app + wired + compressed, total), app: app, wired: wired, compressed: compressed,
                           cached: (pages.externalPages + pages.purgeable) * size, swapUsed: swapUsed, pressure: pressure)
    }
}

// MARK: Power

struct PowerReading: Equatable {
    /// What the whole machine draws, in watts: the system load the power controller reports.
    var systemWatts: Double?
    var batteryPercent: Int?
    var isCharging: Bool
    var onAdapter: Bool
    var adapterWatts: Int?
    var minutesRemaining: Int?
    /// What the battery holds now against what it held new, as System Settings shows Maximum Capacity; and its charge cycles.
    var healthPercent: Int? = nil
    var cycleCount: Int? = nil
}

enum PowerMath {
    /// From the properties of the AppleSmartBattery registry entry. All of them are optional: a desktop Mac has no such entry.
    static func parse(_ d: [String: Any]) -> PowerReading {
        func int(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }
        func signed(_ value: Any?) -> Int64? {
            guard let n = value as? NSNumber else { return nil }
            // A negative current is stored as a huge unsigned number.
            return n.uint64Value > UInt64(Int64.max) ? Int64(bitPattern: n.uint64Value) : n.int64Value
        }
        let onAdapter = (d["ExternalConnected"] as? NSNumber)?.boolValue ?? false
        let telemetry = d["PowerTelemetryData"] as? [String: Any]
        var watts: Double? = int(telemetry?["SystemLoad"]).map { Double($0) / 1000 }
        if watts == nil, !onAdapter, let volts = int(d["Voltage"]), let milliamps = signed(d["Amperage"]), milliamps < 0 {
            // On battery the whole draw comes out of the battery: millivolts × milliamps.
            watts = Double(volts) * Double(-milliamps) / 1_000_000
        }
        let remaining = int(d["TimeRemaining"])
        // The capacities sit in BatteryData on Apple silicon, at the top level on older Macs.
        let data = d["BatteryData"] as? [String: Any] ?? [:]
        let design = int(data["DesignCapacity"]) ?? int(d["DesignCapacity"])
        let nominal = int(data["NominalChargeCapacity"]) ?? int(d["NominalChargeCapacity"]) ?? int(d["AppleRawMaxCapacity"])
        let health = design.flatMap { design in nominal.map { design > 0 ? Int((Double($0) / Double(design) * 100).rounded()) : 0 } }
        return PowerReading(systemWatts: watts, batteryPercent: int(d["CurrentCapacity"]),
                            isCharging: (d["IsCharging"] as? NSNumber)?.boolValue ?? false, onAdapter: onAdapter,
                            adapterWatts: int((d["AdapterDetails"] as? [String: Any])?["Watts"]),
                            minutesRemaining: remaining.flatMap { (1..<65535).contains($0) ? $0 : nil },
                            healthPercent: health.flatMap { $0 > 0 ? min($0, 100) : nil }, cycleCount: int(d["CycleCount"]))
    }
}

// MARK: Processes

enum ProcessMath {
    /// The processes that used the most CPU between two readings of every process's CPU time (nanoseconds), busiest first, in
    /// Activity Monitor's terms: 100 is one core kept busy. A process that is new, or whose time went backwards (a reused pid), is left out.
    static func busiest(previous: [Int32: UInt64], current: [Int32: UInt64], seconds: Double, count: Int) -> [(pid: Int32, percent: Double)] {
        guard seconds > 0 else { return [] }
        return current.compactMap { pid, now -> (pid: Int32, percent: Double)? in
            guard let was = previous[pid], now >= was else { return nil }
            return (pid, Double(now - was) / 1e9 / seconds * 100)
        }
        .filter { $0.percent > 0 }
        .sorted { $0.percent != $1.percent ? $0.percent > $1.percent : $0.pid < $1.pid }
        .prefix(count)
        .map { $0 }
    }
}

// MARK: Counters and rates

enum RateMath {
    /// How much a 32-bit counter grew, across a wrap-around.
    static func delta32(previous: UInt32, current: UInt32) -> UInt64 { UInt64(current &- previous) }

    /// A counter that only ever grows. A reading below the last one (a driver went away) counts as no change.
    static func delta64(previous: UInt64, current: UInt64) -> UInt64 { current >= previous ? current - previous : 0 }

    static func perSecond(_ amount: UInt64, over seconds: Double) -> Double { seconds > 0 ? Double(amount) / seconds : 0 }
}

// MARK: Text

enum SystemFormat {
    /// "18.2 GB", "512 MB", "0 B". Memory counts in powers of 1024, disks in powers of 1000, as macOS shows each.
    static func bytes(_ value: UInt64, binary: Bool) -> String {
        let base = binary ? 1024.0 : 1000.0
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var number = Double(value), index = 0
        while number >= base, index < units.count - 1 { number /= base; index += 1 }
        // Megabytes get a decimal below 10 (1.5 MB/s), gigabytes and up two below 10 and one below 100 (8.00 GB, 18.2 GB).
        let digits = index >= 3 ? (number < 10 ? 2 : number < 100 ? 1 : 0) : index == 2 && number < 10 ? 1 : 0
        return String(format: "%.\(digits)f %@", number, units[index])
    }

    /// Transfer speed in powers of 1000, as network speeds are quoted.
    static func rate(_ bytesPerSecond: Double) -> String {
        bytes(UInt64(max(bytesPerSecond, 0)), binary: false) + "/s"
    }

    /// `17.6 GB` → (`17.6`, `GB`), `14%` → (`14`, `%`), `2.1 MB/s` → (`2.1`, `MB/s`): the figure and its unit, to set in two sizes.
    static func split(_ text: String) -> (number: String, unit: String) {
        guard let last = text.lastIndex(where: \.isNumber) else { return (text, "") }
        let cut = text.index(after: last)
        return (String(text[..<cut]), text[cut...].trimmingCharacters(in: .whitespaces))
    }

    static func percent(_ fraction: Double) -> String { String(format: "%.0f%%", min(max(fraction, 0), 1) * 100) }

    static func watts(_ value: Double) -> String { String(format: value < 100 ? "%.1f W" : "%.0f W", value) }

    /// "3:05" for 185 minutes.
    static func duration(minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }
}
