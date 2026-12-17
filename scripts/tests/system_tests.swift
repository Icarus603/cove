import Foundation
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") { if !ok { failures += 1 }; print(ok ? "ok  " : "FAIL", name, detail) }
func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-9) -> Bool { a.map { abs($0 - b) <= tol } ?? false }

// CPU: two cores. Core 0 spends 30 ticks busy (20 user, 10 system) and 70 idle; core 1 is all idle.
let before = [CoreTicks(user: 100, system: 50, idle: 1000, nice: 0), CoreTicks(user: 10, system: 10, idle: 500, nice: 0)]
let after  = [CoreTicks(user: 120, system: 60, idle: 1070, nice: 0), CoreTicks(user: 10, system: 10, idle: 600, nice: 0)]
let cpu = CPUMath.usage(previous: before, current: after)
check("cpu total", near(cpu?.total, 30.0 / 200), "\(String(describing: cpu?.total))")
check("cpu user / system split", near(cpu?.user, 20.0 / 200) && near(cpu?.system, 10.0 / 200))
check("cpu cores", cpu?.coreCount == 2)
check("figure and unit apart", SystemFormat.split("17.6 GB") == ("17.6", "GB") && SystemFormat.split("14%") == ("14", "%") && SystemFormat.split("2.1 MB/s") == ("2.1", "MB/s") && SystemFormat.split("—") == ("—", ""))
check("cpu with nothing to compare", CPUMath.usage(previous: [], current: after) == nil && CPUMath.usage(previous: before, current: [after[0]]) == nil)
check("cpu with no time passed", CPUMath.usage(previous: before, current: before) == nil)
let wrapped = CPUMath.usage(previous: [CoreTicks(user: UInt32.max - 4, system: 0, idle: 100, nice: 0)], current: [CoreTicks(user: 5, system: 0, idle: 190, nice: 0)])
check("cpu counters wrap around", near(wrapped?.total, 10.0 / 100), "\(String(describing: wrapped?.total))")
check("nice counts as busy", near(CPUMath.usage(previous: [CoreTicks(user: 0, system: 0, idle: 0, nice: 0)], current: [CoreTicks(user: 0, system: 0, idle: 50, nice: 50)])?.total, 0.5))

// Memory, as Activity Monitor counts it. 16 KB pages; 32 GB.
let gib: UInt64 = 1 << 30
let pages = MemoryPages(pageSize: 16384, internalPages: 600_000, externalPages: 300_000, purgeable: 50_000, wired: 130_000, compressed: 20_000)
let mem = MemoryMath.usage(pages: pages, total: 32 * gib, swapUsed: 0, pressureLevel: 1)
check("app memory is internal minus purgeable", mem.app == 550_000 * 16384)
check("used = app + wired + compressed", mem.used == (550_000 + 130_000 + 20_000) * 16384)
check("cached = file-backed + purgeable", mem.cached == 350_000 * 16384)
check("used fraction", near(mem.usedFraction, Double(700_000 * 16384) / Double(32 * gib)))
check("pressure levels", mem.pressure == .normal
      && MemoryMath.usage(pages: pages, total: 32 * gib, swapUsed: 0, pressureLevel: 2).pressure == .warning
      && MemoryMath.usage(pages: pages, total: 32 * gib, swapUsed: 0, pressureLevel: 4).pressure == .critical)
check("purgeable above internal does not underflow", MemoryMath.usage(pages: MemoryPages(pageSize: 4096, internalPages: 5, externalPages: 0, purgeable: 9, wired: 0, compressed: 0), total: gib, swapUsed: 0, pressureLevel: 1).app == 0)
check("used never exceeds the total", MemoryMath.usage(pages: pages, total: gib, swapUsed: 0, pressureLevel: 1).used == gib)
check("swap passes through", MemoryMath.usage(pages: pages, total: 32 * gib, swapUsed: 123, pressureLevel: 1).swapUsed == 123)

// Power: what this kind of Mac reports (millivolts, milliamps, milliwatts).
let plugged: [String: Any] = ["ExternalConnected": true, "IsCharging": true, "CurrentCapacity": 95, "TimeRemaining": 28,
    "AdapterDetails": ["Watts": 68], "PowerTelemetryData": ["SystemLoad": 5792], "Voltage": 13134, "Amperage": 1968]
let p = PowerMath.parse(plugged)
check("system power from telemetry", near(p.systemWatts, 5.792))
check("plugged in and charging", p.onAdapter && p.isCharging && p.batteryPercent == 95 && p.adapterWatts == 68 && p.minutesRemaining == 28)
let unplugged: [String: Any] = ["ExternalConnected": false, "IsCharging": false, "CurrentCapacity": 60, "TimeRemaining": 65535, "Voltage": 12000,
    "Amperage": NSNumber(value: UInt64(bitPattern: -1500))]
let u = PowerMath.parse(unplugged)
check("on battery: draw is volts times amps", near(u.systemWatts, 18.0), "\(String(describing: u.systemWatts))")
check("65535 minutes means unknown", u.minutesRemaining == nil)
check("not on the adapter", !u.onAdapter && u.adapterWatts == nil)
let battery = PowerMath.parse(["CycleCount": 171, "BatteryData": ["DesignCapacity": 6249, "NominalChargeCapacity": 5916]])
check("battery health from BatteryData", battery.healthPercent == 95 && battery.cycleCount == 171, "\(String(describing: battery.healthPercent))")
let busy = ProcessMath.busiest(previous: [1: 0, 2: 1_000_000_000, 3: 5, 4: 500], current: [1: 500_000_000, 2: 3_000_000_000, 3: 5, 4: 100, 5: 9_000_000_000], seconds: 1, count: 2)
check("busiest processes", busy.map(\.pid) == [2, 1] && abs(busy[0].percent - 200) < 1e-9 && abs(busy[1].percent - 50) < 1e-9, "\(busy)")
check("a desktop reports nothing", PowerMath.parse([:]) == PowerReading(systemWatts: nil, batteryPercent: nil, isCharging: false, onAdapter: false, adapterWatts: nil, minutesRemaining: nil))
check("charging current is not a draw", PowerMath.parse(["ExternalConnected": false, "Voltage": 12000, "Amperage": 900]).systemWatts == nil)

// Counters and rates.
check("32-bit counter wraps", RateMath.delta32(previous: UInt32.max - 9, current: 10) == 20 && RateMath.delta32(previous: 5, current: 105) == 100)
check("64-bit counter that went backwards is no change", RateMath.delta64(previous: 100, current: 40) == 0 && RateMath.delta64(previous: 40, current: 100) == 60)
check("rate", near(RateMath.perSecond(3000, over: 2), 1500) && RateMath.perSecond(10, over: 0) == 0)

// Text.
check("bytes (binary)", SystemFormat.bytes(0, binary: true) == "0 B" && SystemFormat.bytes(512 * 1024 * 1024, binary: true) == "512 MB"
      && SystemFormat.bytes(gib * 18 + gib / 5, binary: true) == "18.2 GB" && SystemFormat.bytes(8 * gib, binary: true) == "8.00 GB"
      && SystemFormat.bytes(gib * 412, binary: true) == "412 GB" && SystemFormat.bytes(1000, binary: true) == "1000 B")
check("bytes (decimal)", SystemFormat.bytes(1000, binary: false) == "1 KB" && SystemFormat.bytes(494_000_000_000, binary: false) == "494 GB"
      && SystemFormat.bytes(2_000_000_000_000, binary: false) == "2.00 TB")
check("rate text", SystemFormat.rate(0) == "0 B/s" && SystemFormat.rate(1_500_000) == "1.5 MB/s" && SystemFormat.rate(12_300_000) == "12 MB/s" && SystemFormat.rate(-5) == "0 B/s"
      && SystemFormat.rate(340_000) == "340 KB/s")
check("percent and watts", SystemFormat.percent(0.234) == "23%" && SystemFormat.percent(1.4) == "100%" && SystemFormat.percent(-1) == "0%"
      && SystemFormat.watts(5.792) == "5.8 W" && SystemFormat.watts(112) == "112 W" && SystemFormat.duration(minutes: 185) == "3:05")

// This Mac, for real: the readings must be plausible.
let first = SystemReader.read()
Thread.sleep(forTimeInterval: 0.5)
let second = SystemReader.read()
check("live: cores are read", !first.cpu.isEmpty && first.cpu.count == second.cpu.count && first.cpu.count == ProcessInfo.processInfo.processorCount)
let live = CPUMath.usage(previous: first.cpu, current: second.cpu)
check("live: cpu load is a fraction", live.map { (0...1).contains($0.total) && abs($0.user + $0.system - $0.total) < 1e-9 } == true)
check("live: memory is plausible", first.pages.map {
    let m = MemoryMath.usage(pages: $0, total: first.memoryTotal, swapUsed: first.swapUsed, pressureLevel: first.pressureLevel)
    return m.used > 0 && m.used <= m.total && m.cached <= m.total
} == true)
check("live: the system volume is read", first.diskTotal.map { $0 > 0 } == true && first.diskAvailable.map { $0 <= first.diskTotal! } == true)
check("live: disk counters only grow", second.diskRead >= first.diskRead && second.diskWritten >= first.diskWritten)
check("live: gpu load is a fraction when present", first.gpuUtilization.map { (0...1).contains($0) } ?? true)
check("live: power reads or is absent", first.power.map { $0.batteryPercent.map { (0...100).contains($0) } ?? true } ?? true)
check("live: chip name", !SystemReader.chip().name.isEmpty)
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
