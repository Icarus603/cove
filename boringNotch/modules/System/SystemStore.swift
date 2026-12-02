//
//  SystemStore.swift
//  boringNotch
//
//  The numbers behind the System tab. A reading a second while the tab is showing (and for twenty seconds after it is left, across
//  quick glances); each is compared with the one before for the rates, and the last minute is kept for the small charts.
//

import Foundation

@MainActor
final class SystemStore: ObservableObject {
    static let shared = SystemStore()

    struct Snapshot: Equatable {
        var cpu: CPUUsage?
        var memory: MemoryUsage?
        var gpu: Double?
        var gpuMemory: UInt64?
        var power: PowerReading?
        var diskTotal: UInt64?
        var diskAvailable: UInt64?
        var diskReadRate = 0.0, diskWriteRate = 0.0
        var downRate = 0.0, upRate = 0.0
        var thermal = ProcessInfo.ThermalState.nominal
    }

    static let historyLength = 60

    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var powerHistory: [Double] = []
    @Published private(set) var downHistory: [Double] = []

    /// The Mac's chip and core counts, read once.
    let chip = SystemReader.chip()

    private var task: Task<Void, Never>?
    private var previous: RawSample?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let raw = await Task.detached(priority: .utility) { SystemReader.read() }.value
                guard !Task.isCancelled else { return }
                self?.apply(raw)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        previous = nil   // the first reading after a pause has no sensible partner: the gap would pass for one very quiet second
    }

    private func apply(_ raw: RawSample) {
        var next = Snapshot(thermal: ProcessInfo.processInfo.thermalState)
        if let pages = raw.pages {
            next.memory = MemoryMath.usage(pages: pages, total: raw.memoryTotal, swapUsed: raw.swapUsed, pressureLevel: raw.pressureLevel)
        }
        next.gpu = raw.gpuUtilization
        next.gpuMemory = raw.gpuMemory
        next.power = raw.power
        next.diskTotal = raw.diskTotal
        next.diskAvailable = raw.diskAvailable
        if let before = previous {
            let seconds = raw.time.timeIntervalSince(before.time)
            next.cpu = CPUMath.usage(previous: before.cpu, current: raw.cpu)
            next.diskReadRate = RateMath.perSecond(RateMath.delta64(previous: before.diskRead, current: raw.diskRead), over: seconds)
            next.diskWriteRate = RateMath.perSecond(RateMath.delta64(previous: before.diskWritten, current: raw.diskWritten), over: seconds)
            var down: UInt64 = 0, up: UInt64 = 0
            for (name, now) in raw.net {
                guard let was = before.net[name] else { continue }   // an interface that has just come up has nothing to compare with
                down += RateMath.delta32(previous: was.rx, current: now.rx)
                up += RateMath.delta32(previous: was.tx, current: now.tx)
            }
            next.downRate = RateMath.perSecond(down, over: seconds)
            next.upRate = RateMath.perSecond(up, over: seconds)
            cpuHistory = Self.appended(cpuHistory, next.cpu?.total)
            gpuHistory = Self.appended(gpuHistory, next.gpu)
            powerHistory = Self.appended(powerHistory, next.power?.systemWatts)
            downHistory = Self.appended(downHistory, next.downRate)
        }
        previous = raw
        if next != snapshot { snapshot = next }
    }

    private static func appended(_ history: [Double], _ value: Double?) -> [Double] {
        guard let value else { return history }
        return Array((history + [value]).suffix(historyLength))
    }
}
