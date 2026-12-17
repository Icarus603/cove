//
//  SystemView.swift
//  boringNotch
//
//  The System tab: one card per part of the Mac, each with its number now and, where it moves, the last minute as a small chart.
//

import SwiftUI

struct SystemView: View {
    @ObservedObject private var store = SystemStore.shared

    // A header, two rows of three cards and the busiest processes across the bottom; the tab is always the same height.
    static let cardHeight: CGFloat = 132
    static let stripHeight: CGFloat = 56
    private static let headerHeight: CGFloat = 18
    static let spacing: CGFloat = 8
    static let contentHeight = headerHeight + spacing + cardHeight * 2 + spacing + stripHeight + spacing

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            header.frame(height: Self.headerHeight)
            if let snapshot = store.snapshot {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: 3),
                          spacing: Self.spacing) {
                    cpuCard(snapshot)
                    memoryCard(snapshot)
                    if snapshot.gpu != nil { gpuCard(snapshot) }
                    if snapshot.power?.systemWatts != nil || snapshot.power?.batteryPercent != nil { powerCard(snapshot) }
                    diskCard(snapshot)
                    networkCard(snapshot)
                }
                BusiestStrip(processes: snapshot.busiest)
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
            HStack(spacing: 4) {
                Image(systemName: "power").font(.system(size: 9, weight: .semibold))
                Text(uptimeText).font(.notchNumber(size: 10, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .help(Text(verbatim: uptimeText))
        }
    }

    /// Time since the Mac started, in the user's language ("3天4小時", "3d 4h"). Redrawn with every reading.
    private var uptimeText: String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: ProcessInfo.processInfo.systemUptime) ?? ""
    }

    private var headerText: String {
        let memory = SystemFormat.bytes(ProcessInfo.processInfo.physicalMemory, binary: true)
        return store.chip.name.isEmpty ? memory : store.chip.name + " · " + memory
    }

    // MARK: Cards

    private func cpuCard(_ s: SystemStore.Snapshot) -> some View {
        MetricCard(symbol: "cpu", title: "CPU", hue: .cpu, value: s.cpu.map { SystemFormat.percent($0.total) } ?? "—",
                   tint: (s.cpu?.total ?? 0) > 0.85 ? .orange : .primary) {
            HistoryChart(values: store.cpuHistory, ceiling: 1, hue: .cpu)
            if store.chip.performance + store.chip.efficiency > 0 {
                MetricRow(label: "Cores", value: "\(store.chip.performance)P + \(store.chip.efficiency)E")
            }
            MetricRow(label: "Thermal", value: thermalText(s.thermal), tint: thermalTint(s.thermal))
            MetricRow(label: "Load average", value: s.loadAverage.map { String(format: "%.2f", $0) } ?? "—")
        }
    }

    private func memoryCard(_ s: SystemStore.Snapshot) -> some View {
        // Under pressure the whole card's colour turns, as Activity Monitor's pressure graph does.
        let hue: SystemHue = {
            switch s.memory?.pressure {
            case .warning, .critical: return .alert
            default: return .memory
            }
        }()
        return MetricCard(symbol: "memorychip", title: "Memory", hue: hue, value: s.memory.map { SystemFormat.bytes($0.used, binary: true) } ?? "—",
                          tint: s.memory?.pressure == .normal || s.memory == nil ? .primary : hue.color) {
            MemoryBar(memory: s.memory, hue: hue)
            MetricRow(label: "Cache", value: s.memory.map { SystemFormat.bytes($0.cached, binary: true) } ?? "—")
            MetricRow(label: "Swap", value: s.memory.map { SystemFormat.bytes($0.swapUsed, binary: true) } ?? "—")
            MetricRow(label: "Compressed", value: s.memory.map { SystemFormat.bytes($0.compressed, binary: true) } ?? "—")
        }
    }

    private func gpuCard(_ s: SystemStore.Snapshot) -> some View {
        MetricCard(symbol: "display", title: "GPU", hue: .gpu, value: s.gpu.map { SystemFormat.percent($0) } ?? "—") {
            HistoryChart(values: store.gpuHistory, ceiling: 1, hue: .gpu)
            MetricRow(label: "Memory", value: s.gpuMemory.map { SystemFormat.bytes($0, binary: true) } ?? "—")
            MetricRow(label: "Renderer", value: s.gpuRenderer.map(SystemFormat.percent) ?? "—")
            MetricRow(label: "Tiler", value: s.gpuTiler.map(SystemFormat.percent) ?? "—")
        }
    }

    private func powerCard(_ s: SystemStore.Snapshot) -> some View {
        let power = s.power
        return MetricCard(symbol: "bolt.fill", title: "Power", hue: .power, value: power?.systemWatts.map { SystemFormat.watts($0) } ?? "—") {
            HistoryChart(values: store.powerHistory, ceiling: max(store.powerHistory.max() ?? 0, 10), hue: .power)
            if let percent = power?.batteryPercent {
                MetricRow(label: "Battery", value: "\(percent)%" + (power?.isCharging == true ? " ⚡︎" : ""),
                          tint: percent <= 20 && power?.onAdapter != true ? .red : .secondary)
            }
            if let watts = power?.adapterWatts, power?.onAdapter == true {
                MetricRow(label: "Adapter", value: "\(watts) W")
            } else if let minutes = power?.minutesRemaining {
                MetricRow(label: "Remaining", value: SystemFormat.duration(minutes: minutes))
            }
            if let health = power?.healthPercent {
                MetricRow(label: "Health", value: power?.cycleCount.map { String(localized: "\(health)% · \($0) cycles") } ?? "\(health)%")
            }
        }
    }

    private func diskCard(_ s: SystemStore.Snapshot) -> some View {
        let used: Double = {
            guard let total = s.diskTotal, let free = s.diskAvailable, total > 0 else { return 0 }
            return min(max(1 - Double(free) / Double(total), 0), 1)
        }()
        let hue: SystemHue = used > 0.9 ? .alert : .disk
        return MetricCard(symbol: "internaldrive", title: "Free space", hue: hue, value: s.diskAvailable.map { SystemFormat.bytes($0, binary: false) } ?? "—",
                          tint: used > 0.9 ? hue.color : .primary) {
            FractionBar(fraction: used, hue: hue)
            MetricRow(label: "Read", value: SystemFormat.rate(s.diskReadRate))
            MetricRow(label: "Write", value: SystemFormat.rate(s.diskWriteRate))
            MetricRow(label: "Capacity", value: s.diskTotal.map { SystemFormat.bytes($0, binary: false) } ?? "—")
        }
    }

    private func networkCard(_ s: SystemStore.Snapshot) -> some View {
        MetricCard(symbol: "arrow.up.arrow.down", title: "Network", hue: .network, value: SystemFormat.rate(s.downRate)) {
            HistoryChart(values: store.downHistory, ceiling: max(store.downHistory.max() ?? 0, 100_000), hue: .network)
            MetricRow(symbol: "arrow.down", value: SystemFormat.rate(s.downRate))
            MetricRow(symbol: "arrow.up", value: SystemFormat.rate(s.upRate))
            MetricRow(symbol: "wifi", value: s.wifiSignal.map { signal in
                "\(signal) dBm" + (s.wifiRate.map { $0 > 0 ? String(format: " · %.0f Mbps", $0) : "" } ?? "")
            } ?? "—")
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
    let hue: SystemHue
    let value: String
    var tint: Color = .primary
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(hue.color)
                    .frame(width: 16, height: 16)
                    .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(hue.color.opacity(0.18)))
                Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            let parts = SystemFormat.split(value)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(parts.number).font(.notchNumber(size: 18, weight: .semibold)).foregroundStyle(tint)
                if !parts.unit.isEmpty {
                    Text(parts.unit).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            content
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: SystemView.cardHeight, maxHeight: SystemView.cardHeight, alignment: .topLeading)
        .notchCard()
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
            Text(value).font(.notchNumber(size: 9.5, weight: .medium)).foregroundStyle(tint).lineLimit(1)
        }
    }
}

/// The last minute, drawn against a fixed ceiling so a quiet machine looks quiet.
private struct HistoryChart: View {
    let values: [Double]
    let ceiling: Double
    let hue: SystemHue

    var body: some View {
        GeometryReader { geo in
            // A hairline along the bottom from the start, so a chart that has only just begun still reads as a chart.
            Path { path in
                path.move(to: CGPoint(x: 0, y: geo.size.height - 0.5))
                path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height - 0.5))
            }
            .stroke(Color.white.opacity(0.12), lineWidth: 1)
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
                    .fill(LinearGradient(colors: [hue.color.opacity(0.32), hue.color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(hue.color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(height: 22)
    }
}

private struct FractionBar: View {
    let fraction: Double
    let hue: SystemHue

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(hue.color)
                    .frame(width: geo.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
        .padding(.vertical, 8)   // as tall as a chart, so the rows below start at the same height on every card
    }
}

/// Used memory as Activity Monitor splits it: app memory, then wired, then compressed, each a step fainter.
private struct MemoryBar: View {
    let memory: MemoryUsage?
    let hue: SystemHue

    var body: some View {
        GeometryReader { geo in
            let total = Double(max(memory?.total ?? 1, 1))
            let shares = [memory?.app ?? 0, memory?.wired ?? 0, memory?.compressed ?? 0].map { CGFloat(Double($0) / total) }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                HStack(spacing: 1) {
                    ForEach(shares.indices, id: \.self) { index in
                        Rectangle()
                            .fill(hue.color.opacity([1, 0.6, 0.35][index]))
                            .frame(width: max(geo.size.width * min(shares[index], 1) - 1, 0))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 6)
        .padding(.vertical, 8)   // as tall as a chart, so the rows below start at the same height on every card
    }
}

/// Each card's own colour, from the Song palette (宋人雅色): quiet, low-chroma colours (OKLCH C 0.08 to 0.13) that sit together
/// on the notch's black. Only the warning is strong. Fixed hues, not the accent: they say which part of the Mac a card is about.
struct SystemHue {
    let color: Color

    private init(_ hex: UInt32) {
        color = Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static let cpu = SystemHue(0x74B5D4)       // 天青
    static let memory = SystemHue(0xC76171)    // 胭脂
    static let gpu = SystemHue(0xCBB76A)       // 秋香
    static let power = SystemHue(0xC590C0)     // 藕荷
    static let disk = SystemHue(0x6886BD)      // 黛藍
    static let network = SystemHue(0xBD8D65)   // 茶褐
    static let alert = SystemHue(0xF76143)     // 朱砂: memory under pressure, a nearly full disk
}

/// The three processes using the most CPU, across the bottom. Each sits under a card column, so the strip lines up with the grid above.
private struct BusiestStrip: View {
    let processes: [SystemStore.BusyProcess]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "flame")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 16, height: 16)
                    .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Color.white.opacity(0.12)))
                Text("Busiest right now").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            // A card's content is inset 8 on each side and cards are 8 apart, so columns 24 apart line up with the cards' content.
            HStack(spacing: 24) {
                ForEach(0..<3, id: \.self) { index in
                    entry(index < processes.count ? processes[index] : nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 18)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: SystemView.stripHeight, maxHeight: SystemView.stripHeight, alignment: .topLeading)
        .notchCard()
    }

    @ViewBuilder private func entry(_ process: SystemStore.BusyProcess?) -> some View {
        if let process {
            HStack(spacing: 6) {
                ProcessIcon(appPath: process.appPath)
                Text(verbatim: process.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text(String(format: "%.0f%%", process.percent))
                    .font(.notchNumber(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(verbatim: "—").font(.system(size: 10)).foregroundStyle(.tertiary)
        }
    }
}

/// The app's icon, or a plain one for a process that belongs to no app. Looked up once per bundle.
private struct ProcessIcon: View {
    let appPath: String?
    @MainActor private static var cache: [String: NSImage] = [:]

    var body: some View {
        Group {
            if let appPath {
                Image(nsImage: Self.icon(appPath)).resizable().interpolation(.high)
            } else {
                Image(systemName: "terminal")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.1)))
            }
        }
        .frame(width: 16, height: 16)
    }

    @MainActor private static func icon(_ path: String) -> NSImage {
        if let cached = cache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}
