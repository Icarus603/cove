//
//  SystemModule.swift
//  boringNotch
//

import NotchKit
import SwiftUI

@MainActor
final class SystemModule: NotchModule {
    static let moduleID = "builtin.system"

    let id = SystemModule.moduleID
    var title: String { String(localized: "System") }
    let systemImage = "cpu"
    /// The last of the buttons right of the notch, after Network and Bluetooth.
    let tabOrder = 26
    let placement = ModulePlacement.trailing

    func makeExpandedView() -> AnyView { AnyView(SystemView()) }

    /// Two rows of three cards, fixed: the notch keeps one height on this tab whatever the readings are.
    var preferredContentSize: CGSize? { CGSize(width: 640, height: SystemView.contentHeight) }

    private var deactivateGraceTask: Task<Void, Never>?

    /// Readings run while the tab is showing, with a brief grace period across quick close/reopen glances.
    func activate() {
        deactivateGraceTask?.cancel()
        deactivateGraceTask = nil
        SystemStore.shared.start()
    }

    func deactivate() {
        deactivateGraceTask?.cancel()
        deactivateGraceTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            SystemStore.shared.stop()
        }
    }
}
