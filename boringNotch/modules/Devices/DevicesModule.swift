//
//  DevicesModule.swift
//  boringNotch
//

import NotchKit
import SwiftUI

@MainActor
final class DevicesModule: NotchModule {
    static let moduleID = "builtin.devices"

    let id = DevicesModule.moduleID
    var title: String { String(localized: "Bluetooth") }
    let systemImage = ModuleIcon.bluetooth
    /// A button right of the notch, after Network: the tab bar on the left is already full.
    let tabOrder = 25
    let placement = ModulePlacement.trailing

    /// A fixed height: the header and exactly two devices. Any more scroll, so the page is the same size however many are paired.
    var preferredContentSize: CGSize? {
        CGSize(width: 640, height: DevicesLayout.headerHeight + 2 * DevicesLayout.rowHeight + DevicesLayout.rowSpacing + DevicesLayout.bottomInset)
    }

    func makeExpandedView() -> AnyView { AnyView(DevicesView()) }

    private var deactivateGraceTask: Task<Void, Never>?

    /// Devices are read while the tab is showing, with a brief grace period across quick close/reopen glances.
    func activate() {
        deactivateGraceTask?.cancel()
        deactivateGraceTask = nil
        DevicesStore.shared.start()
    }

    func deactivate() {
        deactivateGraceTask?.cancel()
        deactivateGraceTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            DevicesStore.shared.stop()
        }
    }
}
