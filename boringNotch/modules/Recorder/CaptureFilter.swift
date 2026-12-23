//
//  CaptureFilter.swift
//  boringNotch
//
//  What a recording sees. Which windows are the wallpaper and the files on the Desktop is told by their level, which stays the same
//  from one macOS to the next while the process that draws them does not.
//

import AppKit
import ScreenCaptureKit

enum CaptureTarget: Equatable, Sendable {
    case systemAudio
    case display(CGDirectDisplayID)
    /// A part of a display, in points from its top left.
    case area(CGDirectDisplayID, CGRect)
    case applications([String], CGDirectDisplayID)
    case windows([CGWindowID], CGDirectDisplayID)
    case device(id: String, muted: Bool, preset: DevicePreset)

    enum DevicePreset: String, CaseIterable, Codable, Sendable { case low, medium, high }

    var source: RecordingSource {
        switch self {
        case .systemAudio: return .systemAudio
        case .display: return .screen
        case .area: return .area
        case .applications: return .application
        case .windows: return .window
        case .device: return .device
        }
    }
}

struct CaptureFilter {
    enum Failure: LocalizedError {
        case noDisplay, gone
        var errorDescription: String? {
            switch self {
            case .noDisplay: return String(localized: "No display to record.")
            case .gone: return String(localized: "What you chose is no longer open.")
            }
        }
    }

    let content: SCShareableContent
    let options: RecorderOptions
    /// Cove's overlays that belong in the picture.
    let overlays: [CGWindowID]

    private static let wallpaperLevel = Int(CGWindowLevelForKey(.desktopWindow))
    private static let desktopIconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
    static var ownBundleID: String { Bundle.main.bundleIdentifier ?? "app.cove.notch" }

    private func isWallpaper(_ window: SCWindow) -> Bool { window.windowLayer <= Self.wallpaperLevel }
    private func isDesktopFiles(_ window: SCWindow) -> Bool {
        window.windowLayer == Self.desktopIconLevel && window.owningApplication?.bundleIdentifier == "com.apple.finder"
    }
    private func isOwn(_ window: SCWindow) -> Bool { window.owningApplication?.bundleIdentifier == Self.ownBundleID }
    private var overlayWindows: [SCWindow] { content.windows.filter { overlays.contains($0.windowID) } }
    private var keepsWallpaper: Bool { options.background == .wallpaper }

    private func display(_ id: CGDirectDisplayID) throws -> SCDisplay {
        guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else { throw Failure.noDisplay }
        return display
    }

    func make(for target: CaptureTarget) throws -> SCContentFilter {
        let filter: SCContentFilter
        switch target {
        case .systemAudio, .device:
            return SCContentFilter(display: try display(CGMainDisplayID()), excludingApplications: [], exceptingWindows: [])
        case .display(let id), .area(let id, _):
            var hidden = Set(options.blockedApps)
            if options.hidesControlCenter { hidden.insert("com.apple.controlcenter") }
            hidden.remove(Self.ownBundleID)
            if options.hidesCove { hidden.insert(Self.ownBundleID) }
            // A window named here is the exception to its app: shown when the app is hidden, hidden when the app is shown.
            var exceptions = options.hidesCove ? overlayWindows : []
            exceptions += content.windows.filter { window in
                guard !hidden.contains(window.owningApplication?.bundleIdentifier ?? "") else { return false }
                return (!keepsWallpaper && isWallpaper(window)) || (options.hidesDesktopFiles && isDesktopFiles(window))
            }
            filter = SCContentFilter(display: try display(id),
                                     excludingApplications: content.applications.filter { hidden.contains($0.bundleIdentifier) },
                                     exceptingWindows: exceptions)
        case .applications(let ids, let displayID):
            var shown = Set(ids)
            guard content.applications.contains(where: { shown.contains($0.bundleIdentifier) }) else { throw Failure.gone }
            var exceptions: [SCWindow] = []
            func add(_ bundleID: String, only wanted: (SCWindow) -> Bool) {
                guard shown.insert(bundleID).inserted else { return }
                exceptions += content.windows.filter { $0.owningApplication?.bundleIdentifier == bundleID && !wanted($0) }
            }
            if options.hidesDesktopFiles || !shown.contains("com.apple.finder") { exceptions += content.windows.filter(isDesktopFiles) }
            if !overlays.isEmpty { add(Self.ownBundleID) { overlays.contains($0.windowID) } }
            if keepsWallpaper {
                for owner in Set(content.windows.filter(isWallpaper).compactMap { $0.owningApplication?.bundleIdentifier }) where !owner.isEmpty {
                    add(owner, only: isWallpaper)
                }
            }
            filter = SCContentFilter(display: try display(displayID), including: content.applications.filter { shown.contains($0.bundleIdentifier) },
                                     exceptingWindows: exceptions)
        case .windows(let ids, let displayID):
            let chosen = content.windows.filter { ids.contains($0.windowID) }
            guard let first = chosen.first else { throw Failure.gone }
            if ids.count == 1 { return SCContentFilter(desktopIndependentWindow: first) }
            let backdrop = keepsWallpaper ? content.windows.filter(isWallpaper) : []
            filter = SCContentFilter(display: try display(displayID), including: chosen + overlayWindows + backdrop)
        }
        if #available(macOS 14.2, *) { filter.includeMenuBar = options.includesMenuBar }
        return filter
    }
}

extension RecorderOptions {
    var backgroundColor: CGColor {
        switch background {
        case .wallpaper, .black: return .black
        case .clear: return .clear
        case .white: return .white
        case .gray: return NSColor.systemGray.cgColor
        case .yellow: return NSColor.systemYellow.cgColor
        case .orange: return NSColor.systemOrange.cgColor
        case .green: return NSColor.systemGreen.cgColor
        case .blue: return NSColor.systemBlue.cgColor
        case .red: return NSColor.systemRed.cgColor
        case .custom:
            let c = customBackground.count == 3 ? customBackground : [0, 0, 0]
            return CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
        }
    }
}
