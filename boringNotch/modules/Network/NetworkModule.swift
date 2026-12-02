//
//  NetworkModule.swift
//  boringNotch
//
//  The Network tab: is this connection a good one for Claude? The checks live in NotchKit (NetCheck), this is the
//  module that runs them while the tab is showing.
//

import Combine
import NotchKit
import SwiftUI

@MainActor
final class NetworkModule: NotchModule {
    static let moduleID = "builtin.network"

    let id = NetworkModule.moduleID
    var title: String { String(localized: "Network") }
    let systemImage = "wifi"
    /// First of the buttons right of the notch (then Bluetooth and System): the tab bar on the left is already full, and the right
    /// side has room.
    let tabOrder = 24
    let placement = ModulePlacement.trailing

    var preferredContentSize: CGSize? { CGSize(width: 640, height: NetworkStore.shared.contentHeight) }

    /// The height follows the result, so the host reads the size again when a new one arrives. Delivered on the next turn so the
    /// host reads the size after the result has actually changed.
    var changes: AnyPublisher<Void, Never> {
        NetworkStore.shared.$snapshot.map { _ in () }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    func makeExpandedView() -> AnyView { AnyView(NetworkView()) }

    private var deactivateGraceTask: Task<Void, Never>?

    /// Checks run while the tab is showing, with a brief grace period across quick close/reopen glances.
    func activate() {
        deactivateGraceTask?.cancel()
        deactivateGraceTask = nil
        NetworkStore.shared.start(owner: "notch")
    }

    func deactivate() {
        deactivateGraceTask?.cancel()
        deactivateGraceTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            NetworkStore.shared.stop(owner: "notch")
        }
    }
}
