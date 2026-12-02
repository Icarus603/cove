//
//  SystemView.swift
//  boringNotch
//
//  The System tab: one card per part of the Mac, each with its number now and, where it moves, the last minute as a small chart.
//

import SwiftUI

struct SystemView: View {
    @ObservedObject private var store = SystemStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let snapshot = store.snapshot {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        cpuCard(snapshot)
                        memoryCard(snapshot)
                        if snapshot.gpu != nil { gpuCard(snapshot) }
                        if snapshot.power?.systemWatts != nil || snapshot.power?.batteryPercent != nil { powerCard(snapshot) }
                        diskCard(snapshot)
                        networkCard(snapshot)
                    }
                }
            } else {
                Color.clear
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.green).frame(width: 6, height: 6)
            Text(headerText).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var headerText: String {
        let memory = SystemFormat.bytes(ProcessInfo.processInfo.physicalMemory, binary: true)
        return store.chip.name.isEmpty ? memory : store.chip.name + " · " + memory
    }

    // MARK: Cards

    private func cpuCard(_ s: SystemStore.Snapshot) -> some View {
        MetricCard(symbol: "cpu", title: "CPU", value: s.cpu.map { SystemFormat.percent($0.total) } ?? "—") {
            HistoryChart(values: store.cpuHistory, ceiling: 1)
            if store.chip.performance + store.chip.efficiency > 0 {
                MetricRow(label: "Cores", value: "\(store.chip.performance)P + \(store.chip.efficiency)E")
            }
            MetricRow(label: "Thermal", value: thermalText(s.thermal), tint: thermalTint(s.thermal))
        }
    }

    private func memoryCard(_ s: SystemStore.Snapshot) -> some View {
        let tint: Color = {
            switch s.memory?.pressure {
            case .warning: return .orange
            case .critical: return .red
            default: return .white.opacity(0.85)
            }
        }()
        return MetricCard(symbol: "memorychip", title: "Memory", value: s.memory.map { SystemFormat.bytes($0.used, binary: true) } ?? "—") {
            FractionBar(fraction: s.memory?.usedFraction ?? 0, tint: tint)
            MetricRow(label: "Cache", value: s.memory.map { SystemFormat.bytes($0.cached, binary: true) } ?? "—")
            MetricRow(label: "Swap", value: s.memory.map { SystemFormat.bytes($0.swapUsed, binary: true) } ?? "—")
        }
    }

    private func gpuCard(_ s: SystemStore.Snapshot) -> some View {
        MetricCard(symbol: "display", title: "GPU", value: s.gpu.map { SystemFormat.percent($0) } ?? "—") {
            HistoryChart(values: store.gpuHistory, ceiling: 1)
            if let memory = s.gpuMemory { MetricRow(label: "Memory", value: SystemFormat.bytes(memory, binary: true)) }
        }
    }

    private func powerCard(_ s: SystemStore.Snapshot) -> some View {
        let power = s.power
        return MetricCard(symbol: "bolt.fill", title: "Power", value: power?.systemWatts.map { SystemFormat.watts($0) } ?? "—") {
            HistoryChart(values: store.powerHistory, ceiling: max(store.powerHistory.max() ?? 0, 10))
            if let percent = power?.batteryPercent {
                MetricRow(label: "Battery", value: "\(percent)%" + (power?.isCharging == true ? " ⚡︎" : ""),
                          tint: percent <= 20 && power?.onAdapter != true ? .red : .secondary)
            }
            if let watts = power?.adapterWatts, power?.onAdapter == true {
                MetricRow(label: "Adapter", value: "\(watts) W")
            } else if let minutes = power?.minutesRemaining {
                MetricRow(label: "Remaining", value: SystemFormat.duration(minutes: minutes))
            }
        }
    }

    private func diskCard(_ s: SystemStore.Snapshot) -> some View {
        let used: Double = {
            guard let total = s.diskTotal, let free = s.diskAvailable, total > 0 else { return 0 }
            return min(max(1 - Double(free) / Double(total), 0), 1)
        }()
        return MetricCard(symbol: "internaldrive", title: "Free space", value: s.diskAvailable.map { SystemFormat.bytes($0, binary: false) } ?? "—") {
            FractionBar(fraction: used, tint: used > 0.9 ? .red : .white.opacity(0.85))
            MetricRow(label: "Read", value: SystemFormat.rate(s.diskReadRate))
            MetricRow(label: "Write", value: SystemFormat.rate(s.diskWriteRate))
        }
    }

    private func networkCard(_ s: SystemStore.Snapshot) -> some View {
        MetricCard(symbol: "arrow.up.arrow.down", title: "Network", value: SystemFormat.rate(s.downRate)) {
            HistoryChart(values: store.downHistory, ceiling: max(store.downHistory.max() ?? 0, 100_000))
            MetricRow(symbol: "arrow.down", value: SystemFormat.rate(s.downRate))
            MetricRow(symbol: "arrow.up", value: SystemFormat.rate(s.upRate))
        }
    }

    private func thermalText(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return String(localized: "Nominal")
        case .fair: return String(localized: "Fair")
        case .serious: return String(localized: "Serious")
        case .critical: return String(localized: "Critical")
        @unknown default: return "—"
        }
    }

    private func thermalTint(_ state: ProcessInfo.ThermalState) -> Color {
        switch state {
        case .nominal: return .secondary
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        @unknown default: return .secondary
        }
    }
}

/// A card in the same style as Markets and Bluetooth: what it is, the number, then the chart or bar and a few rows.
private struct MetricCard<Content: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let value: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9)).foregroundStyle(.secondary)
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.7)
            content
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: 150, height: 118, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
        .accessibilityElement(children: .combine)
    }
}

private struct MetricRow: View {
    var label: LocalizedStringKey?
    var symbol: String?
    let value: String
    var tint: Color = .secondary

    init(label: LocalizedStringKey, value: String, tint: Color = .secondary) { self.label = label; self.value = value; self.tint = tint }
    init(symbol: String, value: String) { self.symbol = symbol; self.value = value }

    var body: some View {
        HStack(spacing: 4) {
            if let label { Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary) }
            if let symbol { Image(systemName: symbol).font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            Text(value).font(.system(size: 9.5, weight: .medium, design: .monospaced)).foregroundStyle(tint).lineLimit(1)
        }
    }
}

/// The last minute, drawn against a fixed ceiling so a quiet machine looks quiet.
private struct HistoryChart: View {
    let values: [Double]
    let ceiling: Double

    var body: some View {
        GeometryReader { geo in
            let count = SystemStore.historyLength
            let step = geo.size.width / CGFloat(count - 1)
            let top = max(ceiling, .leastNonzeroMagnitude)
            // The newest reading sits at the right edge; until a minute has passed, the left stays empty.
            let points = values.enumerated().map { index, value in
                CGPoint(x: geo.size.width - CGFloat(values.count - 1 - index) * step,
                        y: geo.size.height * (1 - CGFloat(min(max(value / top, 0), 1))))
            }
            if points.count > 1 {
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(height: 22)
    }
}

private struct FractionBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                Capsule().fill(tint).frame(width: geo.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 4)
        .padding(.vertical, 9)   // as tall as a chart, so the rows below start at the same height on every card
    }
}
