//
//  FileViewerWindow.swift
//  boringNotch
//
//  A window for files opened from outside Cove: a double-click in the Finder, "Open With", or `open`. One window for each
//  opening, in the shape of what it shows, with the same immersive title bar as the photo viewer and the popped-out video.
//

import AppKit
import Combine
import SwiftUI

private final class FileViewerWindow: NSWindow {
    var copyFile: () -> Void = {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "w": performClose(nil); return true
        case "c": copyFile(); return true
        default: return false
        }
    }
}

@MainActor
final class FileViewerController: NSObject, NSWindowDelegate {
    private(set) static var open: [FileViewerController] = []
    private static let minimumSize = NSSize(width: 420, height: 300)
    /// Room for the info panel beside the picture, and for the editor's page of tools.
    private static let infoSize = NSSize(width: 700, height: 440)
    private static let editorSize = NSSize(width: 820, height: 520)
    private static let audioSize = NSSize(width: 460, height: 520)

    let model: FileViewerModel
    private let window: FileViewerWindow
    #if DEBUG
    var debugWindow: NSWindow { window }
    #endif
    private let name = "viewer-\(UUID().uuidString)"

    /// Files opened together share a window; a file that is already open comes forward instead.
    static func open(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL).compactMap { url in ViewerFiles.kind(opening: url).map { (url, $0) } }
        guard let (first, kind) = files.first else { return }
        AppDelegate.current?.closeNotchEverywhere()
        if files.count == 1, let existing = open.first(where: { $0.model.url == first }) { return existing.bringForward() }
        Task {
            let size = await pictureSize(first, kind)
            FileViewerController(files: files.map(\.0), kind: kind, picture: size).bringForward()
        }
    }

    /// Read before the window is made, so that it opens in the right shape. A file still in iCloud would keep it waiting.
    private static func pictureSize(_ url: URL, _ kind: ViewerKind) async -> CGSize? {
        await Task.detached(priority: .userInitiated) { () -> CGSize? in
            if ViewerFiles.isInCloudOnly(url) { return nil }
            switch kind {
            case .image:
                if let meta = PhotoProbe.read(url) { return CGSize(width: meta.width, height: meta.height) }
                return NSImage(contentsOf: url)?.size
            case .video: return await MediaProbe.videoSize(url)
            case .audio: return nil
            }
        }.value
    }

    init(files: [URL], kind: ViewerKind, picture: CGSize?) {
        model = FileViewerModel(files: files, kind: kind)
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = kind == .audio ? Self.audioSize : ViewerFiles.windowSize(
            for: picture ?? CGSize(width: 960, height: 640),
            available: CGSize(width: visible.width * 0.85, height: visible.height * 0.88), minimum: Self.minimumSize)
        window = FileViewerWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.titleVisibility = .hidden
        ImmersiveChrome.configure(window, toolbarIdentifier: "CoveViewerToolbar")
        window.title = files[0].lastPathComponent
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
        window.identifier = NSUserInterfaceItemIdentifier("CoveViewerWindow")
        window.copyFile = { [weak model] in model?.copy() }
        let hosting = NSHostingController(rootView: FileViewerView(model: model, engine: model.engine).coveAccent())
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.delegate = self
        model.window = window
        // A turn later: a publisher fires before the value changes, and the resizing runs the view's update while it lasts, which
        // would then draw the old value and never the new one.
        roomObserver = model.$showInfo.combineLatest(model.$isEditing).dropFirst().receive(on: DispatchQueue.main).sink { [weak self] info, editing in
            self?.setMinimum(editing ? Self.editorSize : info ? Self.infoSize : Self.minimumSize)
        }
        // The toolbar and the hosting controller have both had their say about the size by now.
        var frame = NSRect(origin: .zero, size: size)
        frame.origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        // Each further window a step down and to the right of the one before, as long as it stays on screen.
        if let last = Self.open.last?.window, last.isVisible, !last.styleMask.contains(.fullScreen) {
            let step = CGFloat(Self.open.count % 8) * 24
            frame.origin.x = min(frame.origin.x + step, max(visible.maxX - size.width, visible.minX))
            frame.origin.y = max(frame.origin.y - step, visible.minY)
        }
        window.setFrame(frame, display: false)
        Self.open.append(self)
    }

    private func bringForward() {
        AppActivation.windowOpened(name)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Held here and not in `window.minSize`, which the hosting controller clears at every layout.
    private var minimum = FileViewerController.minimumSize
    private var roomObserver: AnyCancellable?

    /// Grows a window that is smaller than what is opened in it needs.
    private func setMinimum(_ size: NSSize) {
        minimum = size
        guard !window.styleMask.contains(.fullScreen) else { return }
        var frame = window.frame
        let grown = NSSize(width: max(frame.width, size.width), height: max(frame.height, size.height))
        guard grown != frame.size else { return }
        frame.origin.y -= grown.height - frame.height
        frame.size = grown
        if let visible = window.screen?.visibleFrame {
            frame.origin.x = max(min(frame.origin.x, visible.maxX - grown.width), visible.minX)
            frame.origin.y = max(frame.origin.y, visible.minY)
        }
        window.setFrame(frame, display: true, animate: true)
    }

    // MARK: NSWindowDelegate

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(frameSize.width, minimum.width), height: max(frameSize.height, minimum.height))
    }

    func windowWillEnterFullScreen(_ notification: Notification) { ImmersiveChrome.willEnterFullScreen(window) }
    func windowWillExitFullScreen(_ notification: Notification) { ImmersiveChrome.willExitFullScreen(window) }
    func windowDidExitFullScreen(_ notification: Notification) { ImmersiveChrome.didExitFullScreen(window) }

    func windowWillClose(_ notification: Notification) {
        model.close()
        AppActivation.windowClosed(name)
        // Let go of the window and its view once this call has returned.
        DispatchQueue.main.async { [self] in
            window.contentViewController = nil
            Self.open.removeAll { $0 === self }
        }
    }
}
