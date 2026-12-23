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
    /// Where each picture was last looked at with its height filling the window: the middle of the view across the width, 0...1.
    /// Kept between launches, by file path.
    private static let fillCentersKey = "photoFillCenters"
    private static let fillCentersLimit = 5000
    private static var fillCenters: [String: Double] = (UserDefaults.standard.dictionary(forKey: PhotoZoomController.fillCentersKey) as? [String: Double]) ?? [:]
    private static var saving: DispatchWorkItem?

    /// The next picture opens with its height filling the window while this is on: switched on by filling one, off by any other zoom.
    /// Kept between launches too.
    fileprivate(set) var fillMode = UserDefaults.standard.bool(forKey: "photoFillMode") {
        didSet { if fillMode != oldValue { UserDefaults.standard.set(fillMode, forKey: "photoFillMode") } }
    }

    fileprivate func fillCenter(for url: URL) -> CGFloat { CGFloat(Self.fillCenters[url.path] ?? 0.5) }

    fileprivate func remember(fillCenter: CGFloat, for url: URL) {
        Self.fillCenters[url.path] = Double(fillCenter)
        if Self.fillCenters.count > Self.fillCentersLimit {
            for key in Self.fillCenters.keys.prefix(Self.fillCentersLimit / 5) where key != url.path { Self.fillCenters[key] = nil }
        }
        Self.saving?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveFillCenters() }
        Self.saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Also on the way out, so a position held less than half a second is not lost.
    func saveFillCenters() {
        Self.saving?.cancel()
        Self.saving = nil
        UserDefaults.standard.set(Self.fillCenters, forKey: Self.fillCentersKey)
    }

    var isZoomed: Bool { view.map { !$0.isFitted } ?? false }
    func zoom(by factor: CGFloat) { view.map { $0.zoom(to: $0.magnification * factor) } }
    func fit() { view?.fit(animated: true) }
    func actualSize() { view.map { $0.zoom(to: $0.actualMagnification) } }
    /// Goes between the picture's height filling the window and fitted.
    func toggleFillHeight() { view?.toggleFillHeight() }

    /// Whether the next picture will open with its height filling the window.
    var fillsNextPicture: Bool { fillMode }
    /// Decodes a picture in full ahead of time, so it is sharp as soon as it opens.
    nonisolated static func prefetchFull(_ url: URL) { Task(priority: .utility) { _ = await PhotoFullDecoder.shared.decode(url) } }
    /// Lets the decoded pictures go (the viewer closed).
    nonisolated static func releaseDecoded() { Task { await PhotoFullDecoder.shared.clear() } }
}

struct PhotoZoomView: NSViewRepresentable {
    let url: URL
    /// The picture's size in its own pixels, the right way up.
    let pixelSize: CGSize
    let preview: CGImage
    let controller: PhotoZoomController
    /// Off: a picture smaller than the window is shown at its own size, not blown up to fill it.
    var enlargesSmall = true

    func makeNSView(context: Context) -> PhotoZoomScrollView {
        let view = PhotoZoomScrollView(url: url, pixelSize: pixelSize)
        view.enlargesSmall = enlargesSmall
        view.setPreview(preview)
        view.controller = controller
        controller.view = view
        return view
    }

    func updateNSView(_ view: PhotoZoomScrollView, context: Context) {
        view.setPreview(preview)
        controller.view = view
    }
}

/// Full decodes one at a time: a large scroll painting takes hundreds of megabytes, and stepping through several must not
/// decode them all at once. The last few are kept, within a memory budget, so that a photo decoded ahead of time (the next one
/// while this one is looked at) or looked at a moment ago is sharp the instant it opens, not a second or two later.
private actor PhotoFullDecoder {
    static let shared = PhotoFullDecoder()

    private var kept: [(url: URL, version: String, image: CGImage)] = []
    private static let budget = 700_000_000

    func clear() { kept = [] }

    func decode(_ url: URL) -> CGImage? {
        guard let version = Photo.fileVersion(url) else { return nil }
        if let index = kept.firstIndex(where: { $0.url == url && $0.version == version }) {
            let entry = kept.remove(at: index)
            kept.append(entry)
            return entry.image
        }
        guard let image = decodeFile(url) else { return nil }
        kept.append((url, version, image))
        // The oldest go first, but the one just made always stays.
        while kept.count > 1, kept.reduce(0, { $0 + $1.image.bytesPerRow * $1.image.height }) > Self.budget { kept.removeFirst() }
        return image
    }

    private func decodeFile(_ url: URL) -> CGImage? {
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
    /// How far the middle of what can be seen lies from the middle of the view, in points of the view.
    var shift: CGSize = .zero
    /// The picture's height is the window's (filled or fitted): up and down are not the user's to move, whatever the swipe does.
    var locksVertical = false

    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let document = documentView?.frame, rect.width > 0 else { return rect }
        let scale = frame.width / rect.width
        if rect.width > document.width { rect.origin.x = (document.width - rect.width) / 2 - shift.width / scale }
        if rect.height > document.height || locksVertical { rect.origin.y = (document.height - rect.height) / 2 - shift.height / scale }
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
    fileprivate weak var controller: PhotoZoomController?
    private let url: URL
    private let pixelSize: CGSize
    fileprivate var enlargesSmall = true
    private let canvas: PhotoCanvas
    private let centering = CenteringClipView()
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
    /// The picture's height fills the window's; kept through a resize.
    private var fillsHeight = false
    /// The point of the picture the user has in the middle, and the view size it was seen at. A change of the window's size
    /// (full screen) keeps this point: measured while the size is changing, it would be the old left edge with the new width.
    private var heldCenter: CGPoint?
    private var heldSize = CGSize.zero
    private var isLayingOut = false
    /// A very large picture opened while filling the height is shown whole until it can be filled sharply.
    private var awaitingFill = false
    private var preparingFill = false

    init(url: URL, pixelSize: CGSize) {
        self.url = url
        self.pixelSize = pixelSize
        canvas = PhotoCanvas(frame: CGRect(origin: .zero, size: pixelSize))
        super.init(frame: .zero)
        contentView = centering
        documentView = canvas
        drawsBackground = false
        hasVerticalScroller = false
        hasHorizontalScroller = false
        // No rubber band: a swipe past the edge, or up and down on a picture that already fits, pulled it off its middle and let it
        // drift back, and a throw could take it out of the window altogether.
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        automaticallyAdjustsContentInsets = false
        allowsMagnification = true
        minMagnification = 0.001
        maxMagnification = 100
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportMoved), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        zoomLink?.invalidate()
        decoding?.cancel()
        rendering?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didEnterFullScreenNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: nil)
        guard let window else { controller?.saveFillCenters(); return }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowShapeChanged), name: name, object: window)
        }
    }

    @objc private func windowShapeChanged() { needsLayout = true }

    func setPreview(_ image: CGImage) {
        // SwiftUI hands over a new CGImage object on every update (each key press) with the same pixels; giving the layer that
        // again makes it upload the whole preview anew, and the picture is gone until it has.
        if let preview, image === preview || (image.width == preview.width && image.height == preview.height) { return }
        preview = image
        canvas.base.contents = image
        // A very large picture takes a second or two to decode: started on opening, it is ready by the first zoom.
        if pixelSize.width * pixelSize.height > 4_000_000, CGFloat(image.width) < pixelSize.width { decodeFull() }
        refine()
    }

    // MARK: Zoom

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }

    /// The part of the view that can be seen. A full-screen window on a Mac with a camera housing is taller than the screen
    /// below it, and the picture was sized to the whole window and ran off the bottom.
    private var usable: CGRect {
        guard let window, window.styleMask.contains(.fullScreen), let screen = window.screen else { return bounds }
        var area = screen.frame
        area.size.height -= screen.safeAreaInsets.top
        let seen = window.convertToScreen(convert(bounds, to: nil)).intersection(window.frame).intersection(area)
        guard !seen.isNull, seen.width > 0, seen.height > 0 else { return bounds }
        // And what the system itself keeps clear (the camera housing, when the window runs under it).
        let clear = convert(window.convertFromScreen(seen), from: nil).intersection(bounds).intersection(safeAreaRect)
        return clear.isNull || clear.isEmpty ? bounds : clear
    }

    private var shift: CGSize {
        let seen = usable
        return CGSize(width: seen.midX - bounds.midX, height: seen.midY - bounds.midY)
    }

    /// The point of the picture at the middle of what can be seen.
    private func seenCenter() -> CGPoint {
        let visible = contentView.bounds, offset = shift
        return CGPoint(x: visible.midX + offset.width / magnification, y: visible.midY + offset.height / magnification)
    }

    var fitMagnification: CGFloat {
        let seen = usable.size
        guard pixelSize.width > 0, pixelSize.height > 0, seen.width > 0, seen.height > 0 else { return 1 }
        let fitted = min(seen.width / pixelSize.width, seen.height / pixelSize.height)
        return enlargesSmall ? fitted : min(fitted, 1)
    }

    var fillHeightMagnification: CGFloat {
        let seen = usable.size
        guard pixelSize.height > 0, seen.height > 0 else { return 1 }
        return seen.height / pixelSize.height
    }

    /// One pixel of the picture on one pixel of the screen, or twice the fitted size for a picture already that big.
    var actualMagnification: CGFloat { max(1 / backing, fitMagnification * 2) }

    override func layout() {
        isLayingOut = true
        defer { isLayingOut = false; heldSize = frame.size }
        super.layout()
        centering.shift = shift
        let fitted = fitMagnification
        minMagnification = fitted
        maxMagnification = max(fitted * 10, 4 / backing)
        if !openedInMode, frame.width > 0, frame.height > 0, window != nil {
            openedInMode = true
            if controller?.fillMode == true, fillHeightMagnification > fitMagnification * 1.01 {
                if pixelSize.width * pixelSize.height >= CGFloat(PhotoPreviews.minimumPixels), full == nil {
                    awaitingFill = true
                    decodeFull()
                } else {
                    fillHeight(animated: false)
                }
            }
        }
        if !isAnimatingZoom {
            let middle = CGPoint(x: pixelSize.width / 2, y: pixelSize.height / 2)
            let held = heldCenter ?? seenCenter()
            if isFitted { place(fitted, centeredAt: middle) }
            else if fillsHeight { place(max(fillHeightMagnification, fitted), centeredAt: CGPoint(x: held.x, y: middle.y)) }
            else if frame.size != heldSize { place(magnification, centeredAt: held) }
        }
        refine()
    }

    func fit(animated: Bool) {
        awaitingFill = false
        controller?.fillMode = false
        isFitted = true
        fillsHeight = false
        apply(fitMagnification, centeredAt: CGPoint(x: pixelSize.width / 2, y: pixelSize.height / 2), animated: animated)
    }

    func zoom(to proposed: CGFloat, at point: CGPoint? = nil) {
        awaitingFill = false
        let target = min(max(proposed, minMagnification), maxMagnification)
        if target <= fitMagnification * 1.01 { return fit(animated: true) }
        controller?.fillMode = false
        isFitted = false
        fillsHeight = false
        apply(target, centeredAt: point ?? seenCenter(), animated: true)
    }

    /// A picture no wider than the window already fills its height when fitted, so it stays fitted.
    func toggleFillHeight() {
        awaitingFill = false
        let target = fillHeightMagnification
        guard !fillsHeight, target > fitMagnification * 1.01 else { return fit(animated: true) }
        controller?.fillMode = true
        fillHeight(animated: true)
    }

    private func fillHeight(animated: Bool) {
        let remembered = controller?.fillCenter(for: url) ?? 0.5
        isFitted = false
        fillsHeight = true
        apply(min(fillHeightMagnification, maxMagnification), centeredAt: CGPoint(x: remembered * pixelSize.width, y: pixelSize.height / 2), animated: animated)
    }

    /// A picture opened while the mode is on starts filled, at the place it was last looked at.
    private var openedInMode = false

    func toggle(at point: CGPoint) {
        if isFitted { zoom(to: actualMagnification, at: point) } else { fit(animated: true) }
    }

    func pan(dx: CGFloat, dy: CGFloat) {
        stopZoomAnimation()
        var origin = contentView.bounds.origin
        origin.x -= dx / magnification
        origin.y += dy / magnification
        contentView.scroll(to: contentView.constrainBoundsRect(CGRect(origin: origin, size: contentView.bounds.size)).origin)
        reflectScrolledClipView(contentView)
    }

    /// Driven frame by frame from here: the scroll view's own animator moves the picture off its middle on the way (it knows
    /// nothing of `CenteringClipView`), which shows as a flash and an offset when the target is not the middle.
    private struct ZoomAnimation { let start: CFTimeInterval, magnification: CGFloat, center: CGPoint, targetMagnification: CGFloat, targetCenter: CGPoint }
    private var zoomAnimation: ZoomAnimation?
    private var zoomLink: CADisplayLink?
    private var isAnimatingZoom: Bool { zoomAnimation != nil }

    private func apply(_ value: CGFloat, centeredAt point: CGPoint, animated: Bool) {
        stopZoomAnimation()
        let from = seenCenter()
        heldCenter = point
        guard animated, window?.isVisible == true, magnification > 0, abs(value - magnification) > 0.0001 || abs(from.x - point.x) > 0.5 else {
            return place(value, centeredAt: point)
        }
        zoomAnimation = ZoomAnimation(start: CACurrentMediaTime(), magnification: magnification, center: from,
                                      targetMagnification: value, targetCenter: point)
        let link = displayLink(target: self, selector: #selector(zoomStep(_:)))
        link.add(to: .main, forMode: .common)
        zoomLink = link
    }

    @objc private func zoomStep(_ link: CADisplayLink) {
        guard let animation = zoomAnimation else { return stopZoomAnimation() }
        let t = min(1, (CACurrentMediaTime() - animation.start) / 0.22)
        let eased = CGFloat(t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2)
        let value = animation.magnification * pow(animation.targetMagnification / animation.magnification, eased)
        let center = CGPoint(x: animation.center.x + (animation.targetCenter.x - animation.center.x) * eased,
                             y: animation.center.y + (animation.targetCenter.y - animation.center.y) * eased)
        if t >= 1 {
            stopZoomAnimation()
            place(animation.targetMagnification, centeredAt: animation.targetCenter)
        } else {
            place(value, centeredAt: center)
        }
    }

    /// Zoom and position in one step, the clip view's own rule (`CenteringClipView`) deciding where the picture may sit.
    /// `setMagnification(_:centeredAt:)` positions the clip view by itself, which leaves the picture off its middle for a frame.
    private func place(_ value: CGFloat, centeredAt point: CGPoint) {
        magnification = value
        let size = contentView.bounds.size, offset = shift
        let proposed = CGRect(x: point.x - size.width / 2 - offset.width / value, y: point.y - size.height / 2 - offset.height / value, width: size.width, height: size.height)
        contentView.scroll(to: contentView.constrainBoundsRect(proposed).origin)
        reflectScrolledClipView(contentView)
    }

    private func stopZoomAnimation() {
        zoomLink?.invalidate()
        zoomLink = nil
        zoomAnimation = nil
    }

    /// A swipe while the zoom is still moving would fight it for the picture's position; the zoom is over in a fifth of a second.
    override func scrollWheel(with event: NSEvent) {
        guard !isAnimatingZoom else { return }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        awaitingFill = false
        stopZoomAnimation()
        controller?.fillMode = false
        isFitted = false
        fillsHeight = false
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

    @objc private func viewportMoved() {
        centering.locksVertical = isFitted || fillsHeight
        if !isAnimatingZoom, magnification > 0 { holdInside() }
        // Only what the user moved: not the scrolling that a change of size does by itself.
        if !isLayingOut, frame.size == heldSize, magnification > 0 {
            heldCenter = seenCenter()
            if fillsHeight, let controller, pixelSize.width > 0 {
                controller.remember(fillCenter: min(max(seenCenter().x / pixelSize.width, 0), 1), for: url)
            }
        }
        refine()
    }

    /// A hard swipe can carry the view past the picture's edge, on any side, leaving a black band there: put it straight back.
    private func holdInside() {
        let visible = contentView.bounds, offset = shift
        func held(_ origin: CGFloat, _ seen: CGFloat, _ whole: CGFloat, _ shift: CGFloat, locked: Bool) -> CGFloat {
            seen > whole || locked ? (whole - seen) / 2 - shift / magnification : min(max(origin, 0), whole - seen)
        }
        let origin = CGPoint(x: held(visible.origin.x, visible.width, pixelSize.width, offset.width, locked: false),
                             y: held(visible.origin.y, visible.height, pixelSize.height, offset.height, locked: centering.locksVertical))
        guard abs(origin.x - visible.origin.x) > 0.5 || abs(origin.y - visible.origin.y) > 0.5 else { return }
        contentView.scroll(to: origin)
        reflectScrolledClipView(contentView)
    }

    /// A move at the same zoom draws the missing tiles at once; a new zoom is drawn at once too, then no more often than
    /// every 80 ms, the tiles already drawn scaling with the picture meanwhile.
    private func refine() {
        pending?.cancel()
        pending = nil
        guard let preview, pixelSize.width > 0, !preparingFill else { return }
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
            if self.awaitingFill { await self.revealFill(image) } else { self.refine() }
        }
    }

    /// Draws what filling the height will show, while the whole picture is still on screen, then changes over in one step.
    private func revealFill(_ full: CGImage) async {
        let target = min(fillHeightMagnification, maxMagnification), seen = usable.size
        let scale = min(target * backing * pixelSize.width / CGFloat(full.width), 1)
        let width = seen.width / target
        let middle = (controller?.fillCenter(for: url) ?? 0.5) * pixelSize.width
        let region = CGRect(x: min(max(middle - width / 2, 0), max(pixelSize.width - width, 0)), y: 0, width: width, height: pixelSize.height)
        preparingFill = true
        removeTiles()
        level = scale
        let wanted = keys(under: region, of: full).map { ($0, source(of: $0, in: full)) }
        let drawn = await withTaskGroup(of: (TileKey, CGRect, CGImage?).self) { group in
            for (key, source) in wanted {
                group.addTask(priority: .userInitiated) { (key, source, PhotoZoomScrollView.draw(full, source: source, scale: scale)) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        // The user zoomed while it was being drawn: theirs stands.
        guard awaitingFill, isFitted else {
            preparingFill = false
            removeTiles()
            return refine()
        }
        awaitingFill = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (key, source, image) in drawn { show(image, for: key, at: source, of: full) }
        // No redrawing while the zoom changes: halfway through, the view is not yet where these tiles are.
        fillHeight(animated: false)
        preparingFill = false
        refine()
        CATransaction.commit()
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
