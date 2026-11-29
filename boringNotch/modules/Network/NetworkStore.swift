//
//  NetworkStore.swift
//  boringNotch
//
//  Holds the latest network check and decides when to run one: when the tab opens (if the last result is older than five
//  minutes), when the user asks, and a moment after the Mac's network changes (a proxy switched, Wi-Fi changed).
//

import Foundation
import Network
import NotchKit

@MainActor
final class NetworkStore: ObservableObject {
    static let shared = NetworkStore()

    static let autoCheckKey = "network.autoCheck"
    static let revealAddressKey = "network.revealAddress"
    /// A result younger than this is shown as it is when the tab opens.
    static let freshFor: TimeInterval = 300

    @Published private(set) var snapshot: NetSnapshot?
    @Published private(set) var isRunning = false

    /// Who is looking at the result: the notch tab, the details window. Checks run, and the network is watched, while anyone is.
    private var owners: Set<String> = []
    private var isActive: Bool { !owners.isEmpty }
    private var runTask: Task<Void, Never>?
    private var changeTask: Task<Void, Never>?
    private var monitor: NWPathMonitor?
    private var sawFirstPath = false

    private init() {
        UserDefaults.standard.register(defaults: [Self.autoCheckKey: true])
    }

    var report: NetReport? { snapshot.map(NetCheckEvaluator.evaluate) }

    // The notch tab is a header and two rows of three cards, so its height is fixed once there is a result.
    static let cardHeight: CGFloat = 90
    private static let headerHeight: CGFloat = 18
    private static let spacing: CGFloat = 8

    /// The content height the notch should give the tab (the host adds its own header).
    var contentHeight: CGFloat {
        snapshot == nil ? 150 : Self.headerHeight + Self.spacing + Self.cardHeight * 2 + Self.spacing
    }

    func start(owner: String) {
        let wasActive = isActive
        owners.insert(owner)
        if !wasActive { watchNetwork() }
        let isStale = snapshot.map { Date().timeIntervalSince($0.date) > Self.freshFor } ?? true
        if isStale, UserDefaults.standard.bool(forKey: Self.autoCheckKey) { refresh() }
    }

    func stop(owner: String) {
        owners.remove(owner)
        guard !isActive else { return }
        monitor?.cancel()
        monitor = nil
        sawFirstPath = false
        changeTask?.cancel()
        runTask?.cancel()
        runTask = nil
        isRunning = false
    }

    func refresh() {
        guard !isRunning else { return }
        isRunning = true
        runTask = Task { @MainActor in
            let result = await NetCheckRunner().run()
            guard !Task.isCancelled else { return }
            snapshot = result
            isRunning = false
        }
    }

    /// A change of route while the tab is open means the old result may no longer be true. It waits two seconds, because a
    /// switch usually arrives as several changes in a row.
    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.pathChanged() }
        }
        monitor.start(queue: DispatchQueue(label: "cove.network.path"))
        self.monitor = monitor
    }

    private func pathChanged() {
        // The first update only reports the state as it is.
        guard sawFirstPath else { sawFirstPath = true; return }
        guard isActive, UserDefaults.standard.bool(forKey: Self.autoCheckKey) else { return }
        changeTask?.cancel()
        changeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            runTask?.cancel()
            isRunning = false
            refresh()
        }
    }
}
