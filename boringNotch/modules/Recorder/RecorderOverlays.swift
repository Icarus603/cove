//
//  RecorderOverlays.swift
//  boringNotch
//
//  What Cove puts on the screen to be filmed: your camera, a connected iPhone's picture, a ring round the pointer and a magnifier. They
//  are windows like any other; the recording is told their numbers so that they stay in the picture while the rest of Cove is left out.
//

import AppKit
import AVFoundation
import Defaults
import ScreenCaptureKit
import SwiftUI

@MainActor
final class RecorderOverlays: ObservableObject {
    @Published private(set) var cameraID: String?
    @Published private(set) var magnifies = false
    @Published private(set) var showsDevice = false

    /// The overlays on screen changed.
    var onChange: () -> Void = {}

    private var camera: CameraPanel?
    private var device: CameraPanel?
    private var ring: PointerRing?
    private var magnifier: Magnifier?
    private var frame: AreaFrame?
    private var deviceSession: AVCaptureSession?
    private var isFilming = false
    private var filmsOverlays = false
    private var ringObserver: Task<Void, Never>?

    var windowIDs: [CGWindowID] {
        [camera, device, ring?.panel, magnifier?.panel].compactMap { $0 }.filter(\.isVisible).map { CGWindowID($0.windowNumber) }
    }

    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external], mediaType: .video, position: .unspecified).devices
    }

    // MARK: With the recording

    func begin(target: CaptureTarget, session: AVCaptureSession?) {
        isFilming = true
        filmsOverlays = target.source.showsOverlays || target.isSeveralWindows
        if case .area(let id, let rect) = target { frame = AreaFrame(display: id, area: rect) }
        ringObserver = Task { [weak self] in
            for await on in Defaults.updates(.recorderPointerRing) { self?.setRing(on) }
        }
        if filmsOverlays, Defaults[.recorderPointerRing] { setRing(true) }
    }

    func end() {
        isFilming = false
        filmsOverlays = false
        ringObserver?.cancel()
        ringObserver = nil
        frame?.close()
        frame = nil
        ring?.close()
        ring = nil
        setMagnifier(false)
        hideCamera()
        hideDevice()
    }

    private func setRing(_ on: Bool) {
        if on, isFilming, filmsOverlays, ring == nil {
            ring = PointerRing()
        } else if !on, let ring {
            ring.close()
            self.ring = nil
        } else { return }
        onChange()
    }

    // MARK: Magnifier

    func toggleMagnifier() { setMagnifier(!magnifies) }

    private func setMagnifier(_ on: Bool) {
        guard on != magnifies, !on || (isFilming && filmsOverlays) else { return }
        magnifies = on
        if on { magnifier = Magnifier() } else { magnifier?.close(); magnifier = nil }
        onChange()
    }

    // MARK: Camera

    func toggleCamera(_ device: AVCaptureDevice) {
        if cameraID == device.uniqueID { return hideCamera() }
        hideCamera()
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video), let session = Self.session(for: device) else { return }
            let panel = CameraPanel(session: session, size: NSSize(width: 240, height: 240), mirrored: true, fills: true) { [weak self] in self?.hideCamera() }
            camera = panel
            cameraID = device.uniqueID
            panel.orderFrontRegardless()
            DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
            onChange()
        }
    }

    func hideCamera() {
        guard let camera else { return }
        camera.finish()
        self.camera = nil
        cameraID = nil
        onChange()
    }

    // MARK: iPhone and iPad

    /// A phone's picture over the screen being filmed.
    func toggleDevice(_ device: AVCaptureDevice) {
        if showsDevice { return hideDevice() }
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video), let session = Self.session(for: device) else { return }
            showDevice(session)
            DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
        }
    }

    /// The preview of a phone that is itself being recorded.
    func showDevice(_ session: AVCaptureSession) {
        let panel = CameraPanel(session: session, size: NSSize(width: 260, height: 520), mirrored: false, fills: false) { [weak self] in self?.hideDevice() }
        device = panel
        showsDevice = true
        panel.orderFrontRegardless()
        onChange()
    }

    func hideDevice() {
        guard let device else { return }
        // The recording's own session goes on; one made only for the preview ends with it.
        device.finish(stopping: filmsOverlays || !isFilming)
        self.device = nil
        showsDevice = false
        onChange()
    }

    private static func session(for device: AVCaptureDevice) -> AVCaptureSession? {
        let session = AVCaptureSession()
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return nil }
        session.addInput(input)
        return session
    }
}

// MARK: - Panels

/// A borderless panel that floats over everything and never takes the focus.
class RecorderPanel: NSPanel {
    init(frame: NSRect, level: NSWindow.Level = .floating) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    /// Passes every click on to what is beneath it.
    func ignoreMouse() { ignoresMouseEvents = true }
}

/// The camera in a rounded window that is moved by dragging it and resized at its edges; its buttons show under the pointer.
final class CameraPanel: RecorderPanel {
    private let session: AVCaptureSession

    init(session: AVCaptureSession, size: NSSize, mirrored: Bool, fills: Bool, onClose: @escaping () -> Void) {
        self.session = session
        let visible = (NSScreen.withPointer ?? NSScreen.screens[0]).visibleFrame
        super.init(frame: NSRect(x: visible.maxX - size.width - 32, y: visible.minY + 32, width: size.width, height: size.height))
        styleMask.insert(.resizable)
        minSize = NSSize(width: 120, height: 120)
        isMovableByWindowBackground = true
        contentView = NSHostingView(rootView: CameraOverlayView(session: session, mirrored: mirrored, fills: fills, onClose: onClose).coveAccent())
        contentView?.autoresizingMask = [.width, .height]
    }

    func finish(stopping: Bool = true) {
        let session = session
        if stopping { DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() } }
        contentView = nil
        close()
    }
}

private struct CameraOverlayView: View {
    let session: AVCaptureSession
    @State var mirrored: Bool
    let fills: Bool
    let onClose: () -> Void
    @State private var hovering = false

    var body: some View {
        CaptureLayer(session: session, fills: fills)
            .scaleEffect(x: mirrored ? -1 : 1)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    if fills { button("arrow.left.and.right.righttriangle.left.righttriangle.right", "Mirror") { mirrored.toggle() } }
                    button("xmark", "Close", action: onClose)
                }
                .padding(12)
                .opacity(hovering ? 1 : 0)
            }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }

    private func button(_ symbol: String, _ help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(Circle().fill(.black.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .help(Text(help))
    }
}

private struct CaptureLayer: NSViewRepresentable {
    let session: AVCaptureSession
    let fills: Bool

    final class LayerView: NSView {
        override func makeBackingLayer() -> CALayer { AVCaptureVideoPreviewLayer() }
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        view.wantsLayer = true
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
            layer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        }
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) {}
}

// MARK: - The pointer

/// Calls back wherever the pointer goes and whenever a button is pressed or let go, over any app.
@MainActor
private final class PointerWatcher {
    private var monitors: [Any] = []

    init(_ handler: @escaping @MainActor (NSEvent) -> Void) {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                             .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { event in MainActor.assumeIsolated { handler(event) } }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: events, handler: { event in MainActor.assumeIsolated { handler(event) }; return event }) { monitors.append(monitor) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}

/// A quiet ring round the pointer that closes in and takes colour while a button is down: one colour for each button.
@MainActor
private final class PointerRing {
    let panel: RecorderPanel
    private var watcher: PointerWatcher?
    private let ring = CAShapeLayer()
    private static let side: CGFloat = 72

    init() {
        panel = RecorderPanel(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side), level: .screenSaver)
        panel.ignoreMouse()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        view.wantsLayer = true
        ring.frame = view.bounds
        ring.lineWidth = 4
        view.layer?.addSublayer(ring)
        panel.contentView = view
        draw(nil)
        move()
        panel.orderFrontRegardless()
        watcher = PointerWatcher { [weak self] event in
            self?.move()
            switch event.type {
            case .leftMouseDown: self?.draw(SystemHue.cpu)
            case .rightMouseDown: self?.draw(SystemHue.power)
            case .otherMouseDown: self?.draw(SystemHue.gpu)
            case .leftMouseUp, .rightMouseUp, .otherMouseUp: self?.draw(nil)
            default: break
            }
        }
    }

    private func move() {
        let point = NSEvent.mouseLocation
        panel.setFrameOrigin(NSPoint(x: point.x - Self.side / 2, y: point.y - Self.side / 2))
    }

    private func draw(_ hue: SystemHue?) {
        let color = NSColor(hue?.color ?? .gray)
        ring.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: Self.side, height: Self.side).insetBy(dx: hue == nil ? 8 : 14, dy: hue == nil ? 8 : 14), transform: nil)
        ring.strokeColor = color.withAlphaComponent(hue == nil ? 0.55 : 0.95).cgColor
        ring.fillColor = color.withAlphaComponent(hue == nil ? 0.10 : 0.28).cgColor
    }

    func close() {
        watcher?.stop()
        panel.close()
    }
}

/// What is under the pointer, three times as large, beside it.
@MainActor
private final class Magnifier: NSObject {
    let panel: RecorderPanel
    private static let size = NSSize(width: 300, height: 200)
    private static let zoom: CGFloat = 3
    private var watcher: PointerWatcher?
    private let layer = CALayer()
    private var stream: SCStream?
    private var screen: NSScreen
    private let output: Output

    private final class Output: NSObject, SCStreamOutput {
        let layer: CALayer
        init(_ layer: CALayer) { self.layer = layer }

        func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, let image = sample.imageBuffer, let surface = CVPixelBufferGetIOSurface(image)?.takeUnretainedValue() else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = surface
            CATransaction.commit()
        }
    }

    override init() {
        panel = RecorderPanel(frame: NSRect(origin: .zero, size: Self.size), level: .screenSaver)
        screen = NSScreen.withPointer ?? NSScreen.screens[0]
        output = Output(layer)
        super.init()
        panel.ignoreMouse()
        let view = NSView(frame: NSRect(origin: .zero, size: Self.size))
        view.wantsLayer = true
        layer.frame = view.bounds
        layer.backgroundColor = .black
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 2
        layer.borderColor = NSColor(white: 0.12, alpha: 0.75).cgColor
        layer.magnificationFilter = .nearest
        view.layer?.addSublayer(layer)
        panel.contentView = view
        move()
        panel.orderFrontRegardless()
        watcher = PointerWatcher { [weak self] _ in self?.move() }
        watchScreen()
    }

    private func watchScreen() {
        let screen = screen
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { return }
            let own = content.applications.filter { $0.bundleIdentifier == CaptureFilter.ownBundleID }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
            configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            configuration.showsCursor = false
            let stream = SCStream(filter: SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []), configuration: configuration, delegate: nil)
            try? stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: .main)
            self.stream = stream
            try? await stream.startCapture()
        }
    }

    private func move() {
        let point = NSEvent.mouseLocation
        if let now = NSScreen.withPointer, now.displayID != screen.displayID {
            screen = now
            stop()
            watchScreen()
        }
        let frame = screen.frame
        // Below and to the right of the pointer, or on the other side where there is no room.
        var origin = NSPoint(x: point.x + 24, y: point.y - Self.size.height - 24)
        if origin.x + Self.size.width > frame.maxX { origin.x = point.x - Self.size.width - 24 }
        if origin.y < frame.minY { origin.y = point.y + 24 }
        panel.setFrameOrigin(origin)
        let width = Self.size.width / Self.zoom / frame.width, height = Self.size.height / Self.zoom / frame.height
        let x = min(max((point.x - frame.minX) / frame.width - width / 2, 0), 1 - width)
        let y = min(max((point.y - frame.minY) / frame.height - height / 2, 0), 1 - height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsRect = CGRect(x: x, y: y, width: width, height: height)
        CATransaction.commit()
    }

    private func stop() {
        if let stream { Task.detached { try? await stream.stopCapture() } }
        stream = nil
    }

    func close() {
        watcher?.stop()
        stop()
        panel.close()
    }
}

/// A line just outside the area being recorded.
@MainActor
private final class AreaFrame {
    private let panel: RecorderPanel

    init?(display: CGDirectDisplayID, area: CGRect) {
        guard let screen = NSScreen.with(displayID: display) else { return nil }
        let rect = NSRect(x: screen.frame.minX + area.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height).insetBy(dx: -3, dy: -3)
        panel = RecorderPanel(frame: rect)
        panel.ignoreMouse()
        let view = NSView(frame: NSRect(origin: .zero, size: rect.size))
        view.wantsLayer = true
        view.layer?.borderWidth = 2
        view.layer?.borderColor = NSColor(SystemHue.alert.color).cgColor
        view.layer?.cornerRadius = 3
        panel.contentView = view
        panel.orderFrontRegardless()
    }

    func close() { panel.close() }
}

// MARK: - Countdown

/// The seconds left, large, in the middle of the screen; a click on it or Esc calls the recording off.
@MainActor
final class CountdownPanel {
    private let panel: RecorderPanel
    private let model = Model()
    private var monitor: Any?

    private final class Model: ObservableObject { @Published var left = 0 }

    private struct Face: View {
        @ObservedObject var model: Model
        let cancel: () -> Void

        var body: some View {
            Button(action: cancel) {
                VStack(spacing: 4) {
                    Text("\(model.left)")
                        .font(.notchNumber(size: 72, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.snappy, value: model.left)
                    Text("Cancel").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                }
                .frame(width: 168, height: 168)
                .background(RoundedRectangle(cornerRadius: 36, style: .continuous).fill(.black))
                .background(NotchCardBackground(cornerRadius: 36))
            }
            .buttonStyle(.plain)
        }
    }

    init(display: CGDirectDisplayID, cancel: @escaping () -> Void) {
        let frame = (NSScreen.with(displayID: display) ?? NSScreen.screens[0]).frame
        panel = RecorderPanel(frame: NSRect(x: frame.midX - 84, y: frame.midY - 84, width: 168, height: 168), level: .statusBar)
        panel.contentView = NSHostingView(rootView: Face(model: model, cancel: cancel).coveAccent())
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { MainActor.assumeIsolated { cancel() } }
        }
    }

    func show(_ left: Int) {
        model.left = left
        panel.orderFrontRegardless()
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel.close()
    }
}
