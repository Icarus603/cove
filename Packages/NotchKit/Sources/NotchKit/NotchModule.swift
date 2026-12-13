import Combine
import SwiftUI

/// A self-contained feature that lives in the notch (music, shelf, photos…).
///
/// Modules are registered with `ModuleRegistry`; the host renders one tab per
/// enabled module and shows `expandedView` when that tab is selected.
@MainActor
public protocol NotchModule: AnyObject {
    /// Stable identifier, e.g. "builtin.music". Used for persistence and ordering.
    var id: String { get }
    var title: String { get }
    /// SF Symbol name for the tab button.
    var systemImage: String { get }
    /// Lower values come first in the tab bar.
    var tabOrder: Int { get }
    /// Size the host should give the expanded notch while this module is selected
    /// (the content area, below the tab bar). `nil` keeps the host's default.
    var preferredContentSize: CGSize? { get }
    /// Fires whenever `preferredContentSize` may have changed, so the host re-reads it.
    var changes: AnyPublisher<Void, Never> { get }

    /// Content shown when the notch is open and this module's tab is selected.
    func makeExpandedView() -> AnyView

    /// The module's tab became visible. Start timers/games here.
    func activate()
    /// The tab was left or the notch closed. Pause anything running.
    func deactivate()
}

public extension NotchModule {
    var tabOrder: Int { 100 }
    var changes: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var preferredContentSize: CGSize? { nil }
    func activate() {}
    func deactivate() {}
}
