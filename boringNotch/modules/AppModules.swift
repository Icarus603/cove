//
//  AppModules.swift
//  boringNotch
//
//  Hosts the NotchKit registry and the built-in modules.
//

import AppKit
import Defaults
import NotchKit
import SwiftUI

@MainActor
enum AppModules {
    static let disabledKey = "modules.disabled"

    /// The one registry shared by every screen's notch.
    static let registry: ModuleRegistry = {
        var disabled = Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? [])
        if UserDefaults.standard.object(forKey: Defaults.Keys.boringShelf.name) != nil,
           !Defaults[.boringShelf] {
            disabled.insert(NotchViews.shelf.id)
        }
        let registry = ModuleRegistry(disabledIDs: disabled)
        registry.register(HomeModule())
        registry.register(ShelfModule())
        registry.register(PlayerModule())
        registry.register(PhotosModule())
        registry.register(MarketsModule())
        return registry
    }()

    private static var bootstrapped = false

    static func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        _ = registry

        let shelfEnabled = !registry.disabledIDs.contains(NotchViews.shelf.id)
        if Defaults[.boringShelf] != shelfEnabled {
            Defaults[.boringShelf] = shelfEnabled
        }
    }

    static func present(moduleID: String) {
        BoringViewCoordinator.shared.currentView = NotchViews(id: moduleID)
        AppDelegate.current?.openNotchEverywhere()
    }

    // One view model exists per screen but the registry is shared, so modules
    // go live when the first notch opens and pause when the last one closes.
    private static var openNotchCount = 0
    /// True while the notch is open on any screen.
    static var isNotchOpen: Bool { openNotchCount > 0 }

    static func notchOpened() {
        openNotchCount += 1
        if openNotchCount == 1 { registry.notchDidOpen() }
    }

    static func notchClosed() {
        guard openNotchCount > 0 else { return }
        openNotchCount -= 1
        if openNotchCount == 0 { registry.notchDidClose() }
    }

    /// Persists the switch for a module tab.
    static func setEnabled(_ enabled: Bool, id: String) {
        registry.setEnabled(enabled, id: id)
        UserDefaults.standard.set(registry.disabledIDs.sorted(), forKey: disabledKey)
        if id == NotchViews.shelf.id, Defaults[.boringShelf] != enabled {
            Defaults[.boringShelf] = enabled
        }
    }

    /// Size of the open notch: the default, or what the selected module asks for.
    private static let minContentOpenHeight: CGFloat = 120

    static func openSize() -> CGSize {
        guard let content = registry.selected?.preferredContentSize else { return openNotchSize }
        let headerAllowance: CGFloat = 44
        return CGSize(
            width: min(max(content.width + 40, openNotchSize.width), maxOpenNotchSize.width),
            // A page that reports its own height may be shorter than the default open notch (a list with one item
            // needs no more than it holds); the floor only keeps the header and a little body from collapsing.
            height: min(max(content.height + headerAllowance, minContentOpenHeight), maxOpenNotchSize.height)
        )
    }
}

// MARK: - Environment

private struct AlbumArtNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Shared with the closed-notch music view so album art can animate between states.
    var albumArtNamespace: Namespace.ID? {
        get { self[AlbumArtNamespaceKey.self] }
        set { self[AlbumArtNamespaceKey.self] = newValue }
    }
}

// MARK: - Built-in modules

@MainActor
final class HomeModule: NotchModule {
    let id = NotchViews.home.id
    var title: String { String(localized: "Home") }
    let systemImage = "house.fill"
    let tabOrder = 0

    func makeExpandedView() -> AnyView { AnyView(HomeModuleView()) }
}

private struct HomeModuleView: View {
    @Environment(\.albumArtNamespace) private var injectedNamespace
    @Namespace private var fallbackNamespace

    var body: some View {
        NotchHomeView(albumArtNamespace: injectedNamespace ?? fallbackNamespace)
    }
}

@MainActor
final class ShelfModule: NotchModule {
    let id = NotchViews.shelf.id
    var title: String { String(localized: "Shelf") }
    let systemImage = "tray.fill"
    let tabOrder = 10

    func makeExpandedView() -> AnyView { AnyView(ShelfView()) }
}
