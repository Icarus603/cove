//
//  PhotoZoomView.swift
//  boringNotch
//
//  A still picture in a native scroll view: pinch zooms about the pointer, two fingers pan with momentum, a drag pans,
//  double-click goes between "fit" and actual size. A screen-sized decode is always shown; once the zoom asks for more
//  than it holds, the file is decoded in full and the part in view is redrawn from it, so the picture stays sharp at any
//  size without handing the whole bitmap to the layer tree.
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
    let sharp = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for picture in [base, sharp] {
            picture.minificationFilter = .trilinear
            picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(picture)
        }
        base.frame = bounds
        sharp.isHidden = true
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
        scheduleRefine()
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
        scheduleRefine()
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
        scheduleRefine()
    }

    @objc private func viewportMoved() { scheduleRefine() }

    /// Waits for the view to hold still; while it moves, what is already drawn moves and scales with it.
    private func scheduleRefine() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refine() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func refine() {
        guard let preview, pixelSize.width > 0 else { return }
        // Screen pixels wanted for each pixel of the picture, against what the preview holds.
        let wanted = magnification * backing
        guard wanted > CGFloat(preview.width) / pixelSize.width * 1.01 else {
            canvas.sharp.isHidden = true
            canvas.sharp.contents = nil
            return
        }
        guard let full else { return decodeFull() }
        let seen = contentView.bounds
        let region = seen.insetBy(dx: -seen.width / 4, dy: -seen.height / 4).intersection(canvas.bounds).integral
        guard !region.isEmpty else { return }
        let size = pixelSize
        rendering?.cancel()
        rendering = Task { [weak self] in
            let drawn = await Task.detached(priority: .userInitiated) {
                PhotoZoomScrollView.draw(full, region: region, of: size, scale: wanted)
            }.value
            guard !Task.isCancelled, let self, let drawn else { return }
            self.canvas.sharp.frame = region
            self.canvas.sharp.contents = drawn
            self.canvas.sharp.isHidden = false
        }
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

    /// `region` (points of the canvas, origin at the bottom) cut out of the full picture at `scale` screen pixels per
    /// picture pixel, never more pixels than the file has.
    nonisolated static func draw(_ full: CGImage, region: CGRect, of size: CGSize, scale: CGFloat) -> CGImage? {
        let ratio = CGFloat(full.width) / size.width
        let source = CGRect(x: region.minX * ratio, y: (size.height - region.maxY) * ratio,
                            width: region.width * ratio, height: region.height * ratio).integral
        guard let piece = full.cropping(to: source) else { return nil }
        let outScale = min(scale / ratio, 1)
        let width = max(1, Int((CGFloat(piece.width) * outScale).rounded()))
        let height = max(1, Int((CGFloat(piece.height) * outScale).rounded()))
        let space = full.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(piece, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
