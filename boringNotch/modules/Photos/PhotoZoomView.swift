//
//  PhotoZoomView.swift
//  boringNotch
//
//  A still picture in a native scroll view: pinch zooms about the pointer, two fingers pan with momentum, a drag pans,
//  double-click goes between "fit" and actual size. A screen-sized decode is always shown; once the zoom asks for more
//  than it holds, the file is decoded in full and tiles around the part in view are drawn from it, also while it moves, so
//  the picture stays sharp at any size without handing the whole bitmap to the layer tree.
//

import AppKit
import ImageIO
import SwiftUI

/// What the viewer's keys ask of the picture on screen.
@MainActor
final class PhotoZoomController {
    fileprivate weak var view: PhotoZoomScrollView?

    var isZoomed: Bool { view.map { !$0.isFitted } ?? false }
    func zoom(by factor: CGFloat) { view.map { $0.zoom(to: $0.magnification * factor) } }
    func fit() { view?.fit(animated: true) }
    func actualSize() { view.map { $0.zoom(to: $0.actualMagnification) } }
}

struct PhotoZoomView: NSViewRepresentable {
    let url: URL
    /// The picture's size in its own pixels, the right way up.
    let pixelSize: CGSize
    let preview: CGImage
    let controller: PhotoZoomController

    func makeNSView(context: Context) -> PhotoZoomScrollView {
        let view = PhotoZoomScrollView(url: url, pixelSize: pixelSize)
        view.setPreview(preview)
        controller.view = view
        return view
    }

    func updateNSView(_ view: PhotoZoomScrollView, context: Context) {
        view.setPreview(preview)
        controller.view = view
    }
}

/// Full decodes one at a time: a large scroll painting takes hundreds of megabytes, and stepping through several must not
/// decode them all at once.
private actor PhotoFullDecoder {
    static let shared = PhotoFullDecoder()

    func decode(_ url: URL) -> CGImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ] as CFDictionary)
    }
}

/// Keeps a picture smaller than the window in the middle of it.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let document = documentView?.frame else { return rect }
        if rect.width > document.width { rect.origin.x = (document.width - rect.width) / 2 }
        if rect.height > document.height { rect.origin.y = (document.height - rect.height) / 2 }
        return rect
    }
}

/// The document: one point per pixel of the picture, so the scroll view's magnification is points per pixel.
private final class PhotoCanvas: NSView {
    let base = CALayer()
    /// Holds the sharp tiles, over the preview.
    let sharp = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        base.minificationFilter = .trilinear
        base.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        sharp.actions = ["sublayers": NSNull()]
        layer?.addSublayer(base)
        layer?.addSublayer(sharp)
        base.frame = bounds
    }

    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { false }

    private var scroller: PhotoZoomScrollView? { enclosingScrollView as? PhotoZoomScrollView }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { scroller?.toggle(at: convert(event.locationInWindow, from: nil)) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let scroller, !scroller.isFitted else { return }
        scroller.pan(dx: event.deltaX, dy: event.deltaY)
    }
}

final class PhotoZoomScrollView: NSScrollView {
    private let url: URL
    private let pixelSize: CGSize
    private let canvas: PhotoCanvas
    private var preview: CGImage?
    private var full: CGImage?
    private var decoding: Task<Void, Never>?
    private var rendering: Task<Void, Never>?
    private var pending: DispatchWorkItem?
    private var tiles: [TileKey: CALayer] = [:]
    /// Tiles of the zoom before this one, shown until the new ones cover the view.
    private var outgoing: [CALayer] = []
    /// Screen pixels per file pixel the tiles are drawn at; 0 with none.
    private var level: CGFloat = 0
    /// The picture follows the window's size until the user zooms in.
    private(set) var isFitted = true

    init(url: URL, pixelSize: CGSize) {
        self.url = url
        self.pixelSize = pixelSize
        canvas = PhotoCanvas(frame: CGRect(origin: .zero, size: pixelSize))
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = canvas
        drawsBackground = false
        hasVerticalScroller = false
        hasHorizontalScroller = false
        automaticallyAdjustsContentInsets = false
        allowsMagnification = true
        minMagnification = 0.001
        maxMagnification = 100
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportMoved), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        decoding?.cancel()
        rendering?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    func setPreview(_ image: CGImage) {
        guard image !== preview else { return }
        preview = image
        canvas.base.contents = image
        // A very large picture takes a second or two to decode: started on opening, it is ready by the first zoom.
        if pixelSize.width * pixelSize.height > 4_000_000, CGFloat(image.width) < pixelSize.width { decodeFull() }
        refine()
    }

    // MARK: Zoom

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }

    var fitMagnification: CGFloat {
        guard pixelSize.width > 0, pixelSize.height > 0, frame.width > 0, frame.height > 0 else { return 1 }
        return min(frame.width / pixelSize.width, frame.height / pixelSize.height)
    }

    /// One pixel of the picture on one pixel of the screen, or twice the fitted size for a picture already that big.
    var actualMagnification: CGFloat { max(1 / backing, fitMagnification * 2) }

    override func layout() {
        super.layout()
        let fitted = fitMagnification
        minMagnification = fitted
        maxMagnification = max(fitted * 10, 4 / backing)
        if isFitted { magnification = fitted }
        refine()
    }

    func fit(animated: Bool) {
        isFitted = true
        apply(fitMagnification, centeredAt: CGPoint(x: pixelSize.width / 2, y: pixelSize.height / 2), animated: animated)
    }

    func zoom(to proposed: CGFloat, at point: CGPoint? = nil) {
        let target = min(max(proposed, minMagnification), maxMagnification)
        if target <= fitMagnification * 1.01 { return fit(animated: true) }
        isFitted = false
        let visible = contentView.bounds
        apply(target, centeredAt: point ?? CGPoint(x: visible.midX, y: visible.midY), animated: true)
    }

    func toggle(at point: CGPoint) {
        if isFitted { zoom(to: actualMagnification, at: point) } else { fit(animated: true) }
    }

    func pan(dx: CGFloat, dy: CGFloat) {
        var origin = contentView.bounds.origin
        origin.x -= dx / magnification
        origin.y += dy / magnification
        contentView.scroll(to: contentView.constrainBoundsRect(CGRect(origin: origin, size: contentView.bounds.size)).origin)
        reflectScrolledClipView(contentView)
    }

    private func apply(_ value: CGFloat, centeredAt point: CGPoint, animated: Bool) {
        guard animated, window?.isVisible == true else { return setMagnification(value, centeredAt: point) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            animator().setMagnification(value, centeredAt: point)
        }
    }

    override func magnify(with event: NSEvent) {
        isFitted = false
        super.magnify(with: event)
        if event.phase == .ended || event.phase == .cancelled { isFitted = magnification <= fitMagnification * 1.01 }
    }

    override func smartMagnify(with event: NSEvent) {
        toggle(at: canvas.convert(event.locationInWindow, from: nil))
    }

    // MARK: Sharpness

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refine()
    }

    @objc private func viewportMoved() { refine() }

    /// A move at the same zoom draws the missing tiles at once; a new zoom is drawn at once too, then no more often than
    /// every 80 ms, the tiles already drawn scaling with the picture meanwhile.
    private func refine() {
        pending?.cancel()
        pending = nil
        guard let preview, pixelSize.width > 0 else { return }
        // Screen pixels wanted for each pixel of the picture, against what the preview holds.
        let wanted = magnification * backing
        guard wanted > CGFloat(preview.width) / pixelSize.width * 1.01 else { return removeTiles() }
        guard let full else { return decodeFull() }
        let next = min(wanted * pixelSize.width / CGFloat(full.width), 1)
        guard abs(next - level) > next * 0.001 else { return fillTiles() }
        // The first change of a zoom draws at once; while it keeps changing, at most one redraw every 80 ms.
        let wait = max(0, 0.08 - (CACurrentMediaTime() - lastRedraw))
        guard wait > 0 else { return redraw(at: next) }
        let work = DispatchWorkItem { [weak self] in self?.redraw(at: next) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private var lastRedraw: CFTimeInterval = 0

    private func redraw(at next: CGFloat) {
        lastRedraw = CACurrentMediaTime()
        rendering?.cancel()
        rendering = nil
        outgoing += tiles.values
        tiles = [:]
        level = next
        fillTiles()
    }

    private func removeTiles() {
        rendering?.cancel()
        rendering = nil
        (outgoing + tiles.values).forEach { $0.removeFromSuperlayer() }
        outgoing = []
        tiles = [:]
        level = 0
    }

    private func decodeFull() {
        guard decoding == nil else { return }
        let url = url
        decoding = Task { [weak self] in
            let image = await PhotoFullDecoder.shared.decode(url)
            guard !Task.isCancelled, let self, let image else { return }
            self.full = image
            self.refine()
        }
    }

    // MARK: Tiles

    private struct TileKey: Hashable { let column: Int, row: Int }

    /// Screen pixels along a tile's side.
    private static let tileSide: CGFloat = 512

    /// The side of a tile in file pixels, at the current level.
    private var tileSpan: Int { max(1, Int((Self.tileSide / level).rounded(.up))) }

    /// A tile's part of the file (origin at the top), overlapping the next by two screen pixels so no seam shows.
    private func source(of key: TileKey, in full: CGImage) -> CGRect {
        let span = tileSpan, overlap = (2 / level).rounded(.up)
        return CGRect(x: CGFloat(key.column * span), y: CGFloat(key.row * span), width: CGFloat(span) + overlap, height: CGFloat(span) + overlap)
            .intersection(CGRect(x: 0, y: 0, width: full.width, height: full.height))
    }

    /// The tiles under `region` of the canvas (origin at the bottom).
    private func keys(under region: CGRect, of full: CGImage) -> [TileKey] {
        let seen = region.intersection(canvas.bounds)
        guard !seen.isEmpty else { return [] }
        let ratio = CGFloat(full.width) / pixelSize.width, span = CGFloat(tileSpan)
        let columns = Int(seen.minX * ratio / span)...Int(max(seen.minX * ratio, seen.maxX * ratio - 1) / span)
        let top = (pixelSize.height - seen.maxY) * ratio
        let rows = Int(top / span)...Int(max(top, (pixelSize.height - seen.minY) * ratio - 1) / span)
        return rows.flatMap { row in columns.map { TileKey(column: $0, row: row) } }
    }

    /// The tiles still to draw around the view, the nearest to its middle first: the view itself and half as much again on
    /// every side, ready before it scrolls there.
    private func missingTiles() -> [TileKey] {
        guard let full, level > 0 else { return [] }
        let seen = contentView.bounds
        let ratio = CGFloat(full.width) / pixelSize.width, span = CGFloat(tileSpan)
        let middle = CGPoint(x: seen.midX * ratio / span - 0.5, y: (pixelSize.height - seen.midY) * ratio / span - 0.5)
        return keys(under: seen.insetBy(dx: -seen.width / 2, dy: -seen.height / 2), of: full)
            .filter { tiles[$0] == nil }
            .sorted { hypot(CGFloat($0.column) - middle.x, CGFloat($0.row) - middle.y) < hypot(CGFloat($1.column) - middle.x, CGFloat($1.row) - middle.y) }
    }

    private func fillTiles() {
        guard let full else { return }
        // Those left far behind go, so a long pan does not pile them up.
        let kept = Set(keys(under: contentView.bounds.insetBy(dx: -contentView.bounds.width, dy: -contentView.bounds.height), of: full))
        for (key, layer) in tiles where !kept.contains(key) {
            layer.removeFromSuperlayer()
            tiles[key] = nil
        }
        dropOutgoing()
        guard rendering == nil, !missingTiles().isEmpty else { return }
        let scale = level
        rendering = Task { [weak self] in
            // A few at a time, asked for afresh, so the drawing follows the view as it moves.
            while !Task.isCancelled, let batch = self?.missingTiles().prefix(4).map({ ($0, self!.source(of: $0, in: full)) }), !batch.isEmpty {
                let drawn = await withTaskGroup(of: (TileKey, CGRect, CGImage?).self) { group in
                    for (key, source) in batch {
                        group.addTask(priority: .userInitiated) { (key, source, PhotoZoomScrollView.draw(full, source: source, scale: scale)) }
                    }
                    return await group.reduce(into: []) { $0.append($1) }
                }
                guard !Task.isCancelled, let self else { return }
                for (key, source, image) in drawn { self.show(image, for: key, at: source, of: full) }
                self.dropOutgoing()
                if drawn.allSatisfy({ $0.2 == nil }) { break }
            }
            if !Task.isCancelled { self?.rendering = nil }
        }
    }

    private func show(_ image: CGImage?, for key: TileKey, at source: CGRect, of full: CGImage) {
        guard let image, tiles[key] == nil else { return }
        let ratio = CGFloat(full.width) / pixelSize.width
        let tile = CALayer()
        tile.frame = CGRect(x: source.minX / ratio, y: pixelSize.height - source.maxY / ratio, width: source.width / ratio, height: source.height / ratio)
        tile.contents = image
        canvas.sharp.addSublayer(tile)
        tiles[key] = tile
    }

    private func dropOutgoing() {
        guard !outgoing.isEmpty, let full, keys(under: contentView.bounds, of: full).allSatisfy({ tiles[$0] != nil }) else { return }
        outgoing.forEach { $0.removeFromSuperlayer() }
        outgoing = []
    }

    /// `source` (file pixels, origin at the top) cut out of the full picture at `scale` screen pixels per file pixel.
    nonisolated static func draw(_ full: CGImage, source: CGRect, scale: CGFloat) -> CGImage? {
        guard let piece = full.cropping(to: source) else { return nil }
        let width = max(1, Int((CGFloat(piece.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(piece.height) * scale).rounded()))
        let space = full.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(piece, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
