//
//  CaptureChoices.swift
//  boringNotch
//
//  What there is to record right now: displays, apps, windows and connected iPhones, each with a small picture.
//

import AppKit
import AVFoundation
import CoreMediaIO
import Defaults
import ScreenCaptureKit
import SwiftUI

@MainActor
final class CaptureChoices: ObservableObject {
    struct Choice: Identifiable {
        let id: String
        let title: String
        var detail: String?
        var icon: NSImage?
        var picture: NSImage?
        var display: CGDirectDisplayID = CGMainDisplayID()
    }

    @Published private(set) var choices: [Choice] = []
    @Published private(set) var isLoading = false
    @Published var selected: Set<String> = []
    private(set) var source: RecordingSource = .window
    private var loading: Task<Void, Never>?

    func load(_ source: RecordingSource) {
        self.source = source
        loading?.cancel()
        choices = []
        selected = []
        isLoading = true
        if source == .device { Self.allowDevices() }
        loading = Task {
            if source == .device {
                // A phone shows up a moment after macOS is told to look for one, and may be plugged in while this is open.
                while !Task.isCancelled {
                    let found = Self.devices().map { Choice(id: $0.uniqueID, title: $0.localizedName) }
                    if found.map(\.id) != choices.map(\.id) { choices = found }
                    if !found.isEmpty { isLoading = false }
                    try? await Task.sleep(for: .seconds(1))
                    isLoading = false
                }
                return
            }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), !Task.isCancelled else {
                isLoading = false
                return
            }
            let windows = Self.windows(in: content)
            switch source {
            case .screen:
                choices = content.displays.map { display in
                    Choice(id: "\(display.displayID)", title: NSScreen.with(displayID: display.displayID)?.localizedName ?? "\(display.displayID)",
                           detail: "\(display.width) × \(display.height)", display: display.displayID)
                }
            case .application:
                var seen = Set<String>()
                choices = windows.compactMap { window in
                    guard let app = window.owningApplication, seen.insert(app.bundleIdentifier).inserted else { return nil }
                    return Choice(id: app.bundleIdentifier, title: app.applicationName, icon: Self.icon(app), display: Self.display(of: window, in: content))
                }
            default:
                choices = windows.map { window in
                    let app = window.owningApplication
                    let title = window.title ?? ""
                    return Choice(id: "\(window.windowID)", title: title.isEmpty ? app?.applicationName ?? "" : title, detail: app?.applicationName,
                                  icon: app.flatMap(Self.icon), display: Self.display(of: window, in: content))
                }
            }
            isLoading = false
            guard source != .application else { return }
            for index in choices.indices {
                guard !Task.isCancelled, index < choices.count else { return }
                let filter: SCContentFilter
                if source == .screen, let display = content.displays.first(where: { "\($0.displayID)" == choices[index].id }) {
                    filter = SCContentFilter(display: display, excludingWindows: [])
                } else if let window = windows.first(where: { "\($0.windowID)" == choices[index].id }) {
                    filter = SCContentFilter(desktopIndependentWindow: window)
                } else { continue }
                let picture = await Self.picture(filter)
                if !Task.isCancelled, index < choices.count { choices[index].picture = picture }
            }
        }
    }

    func stop() {
        loading?.cancel()
        loading = nil
    }

    func toggle(_ id: String) {
        // Displays and phones are recorded one at a time.
        if source == .screen || source == .device { selected = [id] }
        else if selected.remove(id) == nil { selected.insert(id) }
    }

    /// Several windows or apps are filmed on the display the first of them is on.
    var target: CaptureTarget? {
        let chosen = choices.filter { selected.contains($0.id) }
        guard let first = chosen.first else { return nil }
        switch source {
        case .screen: return .display(first.display)
        case .application: return .applications(chosen.map(\.id), first.display)
        case .window: return .windows(chosen.compactMap { CGWindowID($0.id) }, first.display)
        case .device: return .device(id: first.id, muted: Defaults[.recorderDeviceMuted], preset: Defaults[.recorderDevicePreset])
        case .systemAudio, .area: return nil
        }
    }

    var subject: String? { choices.first { selected.contains($0.id) }?.title }

    // MARK: Finding

    /// Ordinary windows large enough to be meant, without the helpers macOS keeps in the same list.
    static func windows(in content: SCShareableContent) -> [SCWindow] {
        content.windows.filter { window in
            guard window.windowLayer == 0, window.isOnScreen, window.frame.width > 40, window.frame.height > 40,
                  let app = window.owningApplication, !app.applicationName.isEmpty else { return false }
            if app.bundleIdentifier == CaptureFilter.ownBundleID { return !Defaults[.recorderHidesCove] && window.title?.isEmpty == false }
            return !["com.apple.WindowManager", "com.apple.dock", "com.apple.controlcenter", "com.apple.notificationcenterui"].contains(app.bundleIdentifier)
        }
    }

    private static func display(of window: SCWindow, in content: SCShareableContent) -> CGDirectDisplayID {
        func shared(_ display: SCDisplay) -> CGFloat {
            let part = display.frame.intersection(window.frame)
            return part.isNull ? 0 : part.width * part.height
        }
        return content.displays.max { shared($0) < shared($1) }?.displayID ?? CGMainDisplayID()
    }

    private static func icon(_ app: SCRunningApplication) -> NSImage? {
        NSRunningApplication(processIdentifier: app.processID)?.icon
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private static func picture(_ filter: SCContentFilter) async -> NSImage? {
        let size = filter.contentRect.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(320 / size.width, 200 / size.height, 1)
        let configuration = SCStreamConfiguration()
        configuration.width = max(Int(size.width * scale), 2)
        configuration.height = max(Int(size.height * scale), 2)
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    /// Without this macOS keeps the screens of connected iPhones and iPads to itself.
    static func allowDevices() {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var allow: UInt32 = 1
        CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &allow)
    }

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .muxed, position: .unspecified).devices
    }

    // MARK: Without choosing

    /// The front app's topmost window.
    static func recordFrontWindow() {
        guard let front = NSWorkspace.shared.frontmostApplication, !RecorderController.shared.isActive else { return }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let window = list.first { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == front.processIdentifier, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return (bounds["Width"] ?? 0) > 40 && (bounds["Height"] ?? 0) > 40
        }
        guard let id = window?[kCGWindowNumber as String] as? CGWindowID else { return }
        RecorderController.shared.start(.windows([id], CaptureTarget.systemAudio.display), subject: front.localizedName)
    }

    static func chooseArea() {
        guard !RecorderController.shared.isActive else { return }
        AppDelegate.current?.closeNotchEverywhere()
        AreaSelector.show { display, area in RecorderController.shared.start(.area(display, area)) }
    }
}
