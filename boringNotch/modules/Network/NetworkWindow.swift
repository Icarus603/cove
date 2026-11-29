//
//  NetworkWindow.swift
//  boringNotch
//
//  The Network details window: the room the notch does not have. A sidebar of the check groups, and for each check what it does, why
//  it matters, the result, the evidence behind it and what to do about it. The notch tab keeps the summary; this is the detail.
//

import AppKit
import NotchKit
import SwiftUI

@MainActor
final class NetworkWindowController: NSObject, NSWindowDelegate {
    static let shared = NetworkWindowController()

    private(set) var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 700),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = String(localized: "Network Check")
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 860, height: 520)
            window.identifier = NSUserInterfaceItemIdentifier("CoveNetworkWindow")
            let hosting = NSHostingController(rootView: NetworkDetailView().coveAccent())
            hosting.sizingOptions = []
            window.contentViewController = hosting
            window.delegate = self
            if !window.setFrameUsingName("CoveNetworkWindow") { window.center() }
            window.setFrameAutosaveName("CoveNetworkWindow")
            self.window = window
        }
        AppActivation.windowOpened("network")
        AppDelegate.current?.closeNotchEverywhere()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Opening the window is asking to see the checks: run them if none is fresh.
        NetworkStore.shared.start(owner: "window")
    }

    func windowWillClose(_ notification: Notification) {
        AppActivation.windowClosed("network")
        NetworkStore.shared.stop(owner: "window")
        DispatchQueue.main.async { [weak self] in self?.window = nil }
    }
}

/// What the sidebar can show.
enum NetworkPage: Hashable {
    case overview
    case category(CheckCategory)
}

struct NetworkDetailView: View {
    @ObservedObject private var store = NetworkStore.shared
    @AppStorage(NetworkStore.revealAddressKey) private var revealAddress = false
    @State private var page: NetworkPage = .overview
    @State private var copied = false

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } detail: {
            detail
        }
        .frame(minWidth: 860, minHeight: 520)
        .tint(Color.effectiveAccent)
        // The screenshot harness picks a page this way.
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("CoveNetworkSelectPage"))) { note in
            guard let name = note.object as? String else { return }
            page = name == "overview" ? .overview : CheckCategory(rawValue: name).map { .category($0) } ?? .overview
        }
    }

    private var report: NetReport? { store.report }

    // MARK: Sidebar

    private var sidebar: some View {
        List {
            Section {
                sidebarRow(.overview, title: String(localized: "Overview"), symbol: "list.bullet.rectangle", status: report.map { statusOf($0.verdict) })
            }
            Section("Checks") {
                ForEach(CheckCategory.allCases, id: \.self) { category in
                    sidebarRow(.category(category), title: NetworkText.category(category), symbol: NetworkText.symbol(category), status: report?.worst(in: category))
                }
            }
        }
        .listStyle(.sidebar)
        .tint(Color.effectiveAccent)
    }

    private func statusOf(_ verdict: Verdict) -> CheckStatus {
        switch verdict {
        case .suitable: return .pass
        case .risky: return .warning
        case .unsuitable: return .failure
        case .unknown: return .unavailable
        }
    }

    private func sidebarRow(_ target: NetworkPage, title: String, symbol: String, status: CheckStatus?) -> some View {
        let selected = page == target
        return AccentSidebarRow(selected: selected, action: { page = target }) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(selected ? Color.white : Color.effectiveAccent)
                    .frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                if let status, status != .pass {
                    Circle().fill(selected ? Color.white : NetworkText.color(status)).frame(width: 7, height: 7)
                }
            }
        }
    }

    // MARK: Detail

    private var detail: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let snapshot = store.snapshot, let report {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch page {
                        case .overview:
                            NetworkOverviewPage(snapshot: snapshot, report: report, reveal: revealAddress) { page = .category($0) }
                        case .category(let category):
                            NetworkCategoryPage(category: category, snapshot: snapshot, report: report, reveal: revealAddress)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                emptyState
            }
            Divider()
            footer
        }
    }

    private var pageTitle: String {
        switch page {
        case .overview: return String(localized: "Overview")
        case .category(let category): return NetworkText.category(category)
        }
    }

    private var pageSubtitle: String {
        switch page {
        case .overview: return String(localized: "Whether this connection suits Claude")
        case .category(let category): return NetworkText.categorySubtitle(category)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(pageTitle).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text(pageSubtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            ToolbarPillButton(title: revealAddress ? "Hide address" : "Show address", symbol: revealAddress ? "eye.slash" : "eye") { revealAddress.toggle() }
            ToolbarPillButton(title: copied ? "Copied" : "Copy report", symbol: copied ? "checkmark" : "doc.on.doc") { copyReport() }
                .disabled(store.snapshot == nil)
            if store.isRunning {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(height: ToolbarMetrics.height)
            } else {
                ToolbarPillButton(title: "Check Again", symbol: "arrow.clockwise", prominent: true) { store.refresh() }
            }
        }
        .frame(height: ToolbarMetrics.height + 8)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            if store.isRunning {
                ProgressView().controlSize(.regular)
                Text("Checking your connection for Claude…").font(.callout).foregroundStyle(.secondary)
            } else {
                Image(systemName: "network.badge.shield.half.filled").font(.system(size: 34)).foregroundStyle(.secondary)
                Text("Check whether this connection suits Claude.").font(.callout).foregroundStyle(.secondary)
                ToolbarPillButton(title: "Check Now", symbol: "play.fill", prominent: true) { store.refresh() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if let snapshot = store.snapshot {
                Text("Checked \(snapshot.date.formatted(date: .omitted, time: .standard))")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Text("This is what Cove sees. A browser with its own proxy may see something else.")
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func copyReport() {
        guard let snapshot = store.snapshot, let report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(NetworkReportText.make(snapshot: snapshot, report: report, reveal: revealAddress), forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
