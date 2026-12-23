//
//  FileViewerModel.swift
//  boringNotch
//
//  What one viewer window shows: the files it goes through, the one on screen, and the player for sound and video. The files
//  belong to no library: nothing is remembered about them once the window closes.
//

import AppKit
import SwiftUI

@MainActor
final class FileViewerModel: ObservableObject {
    /// Shared by the windows, in a folder of its own that is emptied at launch.
    private static let library: PlayerLibrary = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CoveViewer", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        return PlayerLibrary(directory: folder)
    }()
    private static let defaults = UserDefaults(suiteName: "app.cove.viewer")!

    enum Content: Equatable {
        case loading, image, video, audio
        case failed(String)
    }

    @Published private(set) var files: [URL]
    @Published private(set) var url: URL
    @Published private(set) var kind: ViewerKind
    @Published private(set) var content: Content = .loading
    /// What was read of a picture file. It has no place in the photo library, so its id means nothing.
    @Published private(set) var photo: Photo?
    @Published private(set) var image: CGImage?
    @Published private(set) var isTransparent = false
    @Published private(set) var media: MediaItem?
    @Published private(set) var mediaSize: CGSize?
    @Published private(set) var artwork: NSImage?
    @Published var chromeVisible = true
    @Published var showInfo = false
    @Published var isEditing = false

    let zoomer = PhotoZoomController()
    let engine: PlayerEngine
    weak var window: NSWindow?

    private var loading: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var chromeTimer: Timer?
    private var lastActivity = Date()
    /// The pictures on either side, decoded ahead.
    private var ahead: [URL: Picture] = [:]
    private var closed = false

    /// `files` is what was opened together; one file on its own is followed by the rest of its folder.
    init(files: [URL], kind: ViewerKind) {
        self.files = files
        url = files[0]
        self.kind = kind
        engine = PlayerEngine(library: Self.library, defaults: Self.defaults, playbackSource: "\(ExclusivePlayback.cove).viewer.\(UUID().uuidString)")
        engine.stepOutside = { [weak self] in self?.step($0) }
        load()
        guard files.count == 1 else { return }
        let first = files[0]
        Task {
            let all = await Task.detached(priority: .userInitiated) { ViewerFiles.neighbours(of: first, kind: kind) }.value
            self.files = all
            lookAhead()
        }
    }

    var index: Int { files.firstIndex(of: url) ?? 0 }
    var canEdit: Bool { content == .image && PhotoFormats.support(of: url) == .supported && PhotoExporter.canEdit(url) }
    var isGIF: Bool { url.pathExtension.lowercased() == "gif" }

    func canStep(_ offset: Int) -> Bool { files.indices.contains(index + offset) }

    func step(_ offset: Int) {
        guard canStep(offset), !isEditing else { return }
        show(files[index + offset])
    }

    /// A copy saved by the editor takes its place beside the original and is shown.
    func showSaved(_ saved: URL) {
        isEditing = false
        if !files.contains(saved) { files.insert(saved, at: min(index + 1, files.count)) }
        show(saved)
    }

    private func show(_ next: URL) {
        guard next != url, let kind = ViewerFiles.kind(opening: next) else { return }
        url = next
        self.kind = kind
        load()
    }

    func close() {
        closed = true
        loading?.cancel(); watching?.cancel()
        chromeTimer?.invalidate(); chromeTimer = nil
        engine.stop()
        ahead = [:]
        PhotoZoomController.releaseDecoded()
    }

    // MARK: Loading

    /// A picture as it is first shown: small enough for the screen, and what the file says of itself.
    struct Picture {
        let photo: Photo
        let image: CGImage
        let isTransparent: Bool

        static func read(_ url: URL, maxPixel: Int) -> Picture? {
            let vector = url.pathExtension.lowercased() == "svg"
            guard let cg = vector ? drawVector(url) : PhotoThumbnails.makeThumbnail(url: url, maxPixel: maxPixel) else { return nil }
            let meta = PhotoProbe.read(url)
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let photo = Photo(id: -1, path: url.path, name: url.lastPathComponent, width: meta?.width ?? cg.width, height: meta?.height ?? cg.height,
                              taken: meta?.taken ?? values?.contentModificationDate ?? Date(), added: Date(), size: Int64(values?.fileSize ?? 0),
                              isMissing: false, version: Photo.fileVersion(url) ?? "")
            return Picture(photo: photo, image: cg, isTransparent: hasClearPixels(cg))
        }

        /// A drawing has no pixels of its own: drawn once, large enough to be zoomed into.
        private static func drawVector(_ url: URL) -> CGImage? {
            guard let drawing = NSImage(contentsOf: url), drawing.size.width > 0, drawing.size.height > 0 else { return nil }
            let scale = min(4, 4096 / max(drawing.size.width, drawing.size.height))
            let width = max(1, Int(drawing.size.width * scale)), height = max(1, Int(drawing.size.height * scale))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            drawing.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
            NSGraphicsContext.restoreGraphicsState()
            return context.makeImage()
        }

        /// Many opaque pictures carry an alpha channel they do not use (every screenshot does), so the pixels decide: a small copy
        /// is looked at.
        private static func hasClearPixels(_ image: CGImage) -> Bool {
            guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return false }
            let side = 64
            var alpha = [UInt8](repeating: 0, count: side * side)
            let drawn = alpha.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            // A window's screenshot is clear only at its rounded corners and shadow; that much stays on black.
            return drawn && alpha.lazy.filter { $0 < 128 }.count > side * side / 20
        }
    }

    private var screenPixels: Int {
        let screen = window?.screen ?? NSScreen.main
        return min(6000, Int(max(screen?.frame.width ?? 1600, screen?.frame.height ?? 1000) * (screen?.backingScaleFactor ?? 2)))
    }

    private func load() {
        loading?.cancel(); watching?.cancel()
        engine.stop()
        let url = url
        if kind == .image {
            media = nil; artwork = nil; mediaSize = nil
            if let ready = ahead[url], ready.photo.version == Photo.fileVersion(url) { return show(ready) }
        } else {
            photo = nil; image = nil
        }
        content = .loading
        loading = Task {
            if kind == .image {
                let limit = screenPixels
                let picture = await Task.detached(priority: .userInitiated) { Picture.read(url, maxPixel: limit) }.value
                guard !Task.isCancelled, !closed else { return }
                if let picture { show(picture) } else { fail(url, String(localized: "This picture cannot be opened.")) }
            } else {
                await loadMedia(url)
            }
        }
    }

    private func show(_ picture: Picture) {
        photo = picture.photo
        image = picture.image
        isTransparent = picture.isTransparent
        content = .image
        ahead[url] = picture
        poke()
        lookAhead()
        watch(picture.photo)
    }

    private func loadMedia(_ url: URL) async {
        let item = await Self.library.item(for: url)
        guard !Task.isCancelled, !closed else { return }
        guard let item else { return fail(url, String(localized: "This file cannot be played.")) }
        media = item
        kind = item.kind == .video ? .video : .audio
        mediaSize = item.kind == .video ? await MediaProbe.videoSize(url) : nil
        artwork = item.kind == .audio ? await MediaProbe.artwork(url) : nil
        guard !Task.isCancelled, !closed else { return }
        content = item.kind == .video ? .video : .audio
        engine.play(ids: [item.id], start: item.id, resume: false)
        poke()
    }

    private func fail(_ url: URL, _ reason: String) {
        photo = nil; image = nil; media = nil
        content = .failed(FileManager.default.fileExists(atPath: url.path) ? reason : String(localized: "The file could not be found."))
        poke()
    }

    /// Decodes the pictures on either side, and lets go of those further away.
    private func lookAhead() {
        let near = [index + 1, index - 1].filter(files.indices.contains).map { files[$0] }
        ahead = ahead.filter { near.contains($0.key) || $0.key == url }
        let limit = screenPixels
        for next in near where ahead[next] == nil && ViewerFiles.kind(of: next) == .image {
            Task {
                let picture = await Task.detached(priority: .utility) { ViewerFiles.isInCloudOnly(next) ? nil : Picture.read(next, maxPixel: limit) }.value
                guard let picture, !closed, abs((files.firstIndex(of: next) ?? .min / 2) - index) <= 1 else { return }
                ahead[next] = picture
            }
        }
    }

    /// A picture written again while it is open (an export, a plot) shows its new self.
    private func watch(_ photo: Photo) {
        watching = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(300))
                guard !Task.isCancelled, !isEditing, let version = Photo.fileVersion(photo.url), version != photo.version else { continue }
                let limit = screenPixels
                let picture = await Task.detached(priority: .userInitiated) { Picture.read(photo.url, maxPixel: limit) }.value
                // Half written: looked at again the next time round.
                guard !Task.isCancelled, let picture, picture.photo.version == version else { continue }
                return show(picture)
            }
        }
    }

    // MARK: Controls

    /// Sound has nothing to cover, and a paused or failed video keeps its controls.
    private var controlsMayHide: Bool {
        switch content {
        case .image: return true
        case .video: return engine.isPlaying
        default: return false
        }
    }

    func poke() {
        lastActivity = Date()
        if !chromeVisible { chromeVisible = true }
        scheduleHide()
    }

    private func scheduleHide() {
        guard chromeTimer == nil, controlsMayHide else { return }
        let remaining = max(lastActivity.addingTimeInterval(2.5).timeIntervalSinceNow, 0) + 0.05
        chromeTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.chromeTimer = nil
                guard self.controlsMayHide else { return }
                if Date().timeIntervalSince(self.lastActivity) >= 2.5 {
                    self.chromeVisible = false
                    if self.window?.styleMask.contains(.fullScreen) == true { NSCursor.setHiddenUntilMouseMoves(true) }
                } else {
                    self.scheduleHide()
                }
            }
        }
    }

    func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }
}
