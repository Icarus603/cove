//
//  AreaSelector.swift
//  boringNotch
//
//  Choosing a part of the screen: every display is dimmed, a rectangle is drawn, moved or pulled at its edges, and the bar beneath it
//  starts the recording. The last area drawn on a display is there again next time.
//

import AppKit
import Defaults
import SwiftUI

@MainActor
final class AreaSelector {
    private static var current: AreaSelector?
    private var panels: [NSPanel] = []

    /// Shows the selector; `start` gets the display and the area on it, from the top left.
    static func show(start: @escaping (CGDirectDisplayID, CGRect) -> Void) {
        current?.close()
        let selector = AreaSelector()
        current = selector
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let panel = KeyPanel(frame: screen.frame, level: .screenSaver)
            let view = AreaSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let key = screen.displayUUID ?? "\(id)"
            if let saved = Defaults[.recorderAreas][key], saved.count == 4 {
                view.selection = NSRect(x: saved[0], y: saved[1], width: saved[2], height: saved[3]).intersection(view.bounds)
            }
            view.onDraw = { [weak selector, weak view] in selector?.panels.compactMap { $0.contentView as? AreaSelectionView }.filter { $0 !== view }.forEach { $0.selection = .null } }
            view.onCancel = { [weak selector] in selector?.close() }
            view.onStart = { [weak selector] rect in
                Defaults[.recorderAreas][key] = [rect.minX, rect.minY, rect.width, rect.height]
                selector?.close()
                start(id, RecorderMath.areaOnDisplay(rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), screenFrame: screen.frame))
            }
            panel.contentView = view
            panel.orderFrontRegardless()
            selector.panels.append(panel)
        }
        let first = selector.panels.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? selector.panels.first
        first?.makeKey()
        first?.makeFirstResponder(first?.contentView)
    }

    private func close() {
        panels.forEach { $0.close() }
        panels = []
        if Self.current === self { Self.current = nil }
    }

    private final class KeyPanel: RecorderPanel {
        override var canBecomeKey: Bool { true }
    }
}

private final class AreaSelectionView: NSView {
    var onStart: (NSRect) -> Void = { _ in }
    var onCancel: () -> Void = {}
    var onDraw: () -> Void = {}
    var selection = NSRect.null { didSet { needsDisplay = true; layoutBar() } }

    private enum Drag { case drawing(NSPoint), moving(NSPoint, NSRect), pulling(x: Int, y: Int, NSRect) }
    private var drag: Drag?
    private var bar: NSHostingView<AreaBar>?
    private static let smallest: CGFloat = 40
    private static let grip: CGFloat = 8

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var isUsable: Bool { !selection.isNull && selection.width >= Self.smallest && selection.height >= Self.smallest }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()
        guard !selection.isNull, selection.width > 0, selection.height > 0 else {
            hint()
            return
        }
        NSGraphicsContext.current?.cgContext.clear(selection)
        // Not quite clear, so that a click inside still belongs to this window.
        NSColor.black.withAlphaComponent(0.01).setFill()
        selection.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        let line = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
        line.lineWidth = 1
        line.stroke()
        guard isUsable else { return }
        NSColor.white.setFill()
        for point in handles { NSBezierPath(ovalIn: NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)).fill() }
    }

    private var handles: [NSPoint] {
        [selection.minX, selection.midX, selection.maxX].flatMap { x in [selection.minY, selection.midY, selection.maxY].map { NSPoint(x: x, y: $0) } }
            .filter { $0 != NSPoint(x: selection.midX, y: selection.midY) }
    }

    private func hint() {
        let text = String(localized: "Drag to choose an area · Esc to cancel")
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.85)]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attributes)
    }

    private func layoutBar() {
        guard isUsable, drag == nil else { bar?.isHidden = true; return }
        let face = AreaBar(width: Int(selection.width), height: Int(selection.height), cancel: { [weak self] in self?.onCancel() }, start: { [weak self] in self?.start() })
        if let bar { bar.rootView = face } else {
            let bar = NSHostingView(rootView: face)   // .coveAccent() is in AreaBar
            addSubview(bar)
            self.bar = bar
        }
        guard let bar else { return }
        let size = bar.fittingSize
        // Beneath the area, above it when there is no room, inside it when it fills the screen.
        var y = selection.minY - size.height - 12
        if y < 8 { y = selection.maxY + 12 }
        if y + size.height > bounds.maxY - 40 { y = selection.minY + 16 }
        bar.frame = NSRect(x: min(max(selection.midX - size.width / 2, 8), bounds.maxX - size.width - 8), y: y, width: size.width, height: size.height)
        bar.isHidden = false
    }

    // MARK: Mouse and keys

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, isUsable, selection.contains(point) { return start() }
        if isUsable, selection.insetBy(dx: -Self.grip, dy: -Self.grip).contains(point) {
            let x = abs(point.x - selection.minX) <= Self.grip ? -1 : abs(point.x - selection.maxX) <= Self.grip ? 1 : 0
            let y = abs(point.y - selection.minY) <= Self.grip ? -1 : abs(point.y - selection.maxY) <= Self.grip ? 1 : 0
            drag = x == 0 && y == 0 ? .moving(point, selection) : .pulling(x: x, y: y, selection)
        } else {
            drag = .drawing(point)
            selection = .null
            onDraw()
        }
        layoutBar()
    }

    override func mouseDragged(with event: NSEvent) {
        let raw = convert(event.locationInWindow, from: nil)
        let point = NSPoint(x: min(max(raw.x, 0), bounds.maxX), y: min(max(raw.y, 0), bounds.maxY))
        switch drag {
        case .drawing(let from):
            selection = NSRect(x: min(from.x, point.x), y: min(from.y, point.y), width: abs(from.x - point.x), height: abs(from.y - point.y)).integral.intersection(bounds)
        case .moving(let from, let rect):
            var moved = rect.offsetBy(dx: (raw.x - from.x).rounded(), dy: (raw.y - from.y).rounded())
            moved.origin.x = min(max(moved.minX, 0), bounds.maxX - rect.width)
            moved.origin.y = min(max(moved.minY, 0), bounds.maxY - rect.height)
            selection = moved
        case .pulling(let x, let y, let rect):
            var (left, right, low, high) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
            if x < 0 { left = min(point.x, right - Self.smallest) }
            if x > 0 { right = max(point.x, left + Self.smallest) }
            if y < 0 { low = min(point.y, high - Self.smallest) }
            if y > 0 { high = max(point.y, low + Self.smallest) }
            selection = NSRect(x: left, y: low, width: right - left, height: high - low).integral.intersection(bounds)
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        if !isUsable { selection = .null }
        layoutBar()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onCancel()
        case 36, 76: start()
        default: break
        }
    }

    private func start() { if isUsable { onStart(selection) } }
}

private struct AreaBar: View {
    let width: Int
    let height: Int
    let cancel: () -> Void
    let start: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(width) × \(height)").font(.notchNumber(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 6)
            ToolbarPillButton(title: "Cancel", action: cancel)
            ToolbarPillButton(title: "Record", symbol: "record.circle", prominent: true, action: start)
        }
        .padding(8)
        .background(Capsule().fill(.black))
        .background(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .coveAccent()
        .fixedSize()
    }
}
