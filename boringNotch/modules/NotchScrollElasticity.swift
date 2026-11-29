//
//  NotchScrollElasticity.swift
//  boringNotch
//
//  No rubber band in the notch. A scroll view at its start or end lets a stray trackpad touch pull its content past the edge and
//  spring it back, which in a small fixed panel reads as the content shifting by itself. Every scroll view that goes into a notch
//  window is set to stop at its edge, so no tab has to remember to.
//
//  The same goes for sideways drift. SwiftUI nudges a scroll view's offset by a few points while it lays things out as the notch opens,
//  closes or resizes. Whatever moves a horizontal scroll view a little without the user's wheel is put back.
//

import AppKit
import ObjectiveC

enum NotchScrollElasticity {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let selector = #selector(NSView.viewDidMoveToWindow)
        // Only NSScrollView gets the new behaviour: its own method if it has one, otherwise a new override that calls up to NSView's.
        guard let inherited = class_getInstanceMethod(NSView.self, selector) else { return }
        typealias Function = @convention(c) (AnyObject, Selector) -> Void
        let own = class_getInstanceMethod(NSScrollView.self, selector)
        let previous = unsafeBitCast(method_getImplementation(own ?? inherited), to: Function.self)
        let block: @convention(block) (NSScrollView) -> Void = { view in
            previous(view, selector)
            view.configureForNotch()
        }
        let imp = imp_implementationWithBlock(block)
        if let own, own != inherited, class_getMethodImplementation(NSScrollView.self, selector) == method_getImplementation(own) {
            method_setImplementation(own, imp)
        } else {
            class_addMethod(NSScrollView.self, selector, imp, method_getTypeEncoding(inherited))
        }
    }
}

extension NSScrollView {
    fileprivate func configureForNotch() {
        guard window is BoringNotchWindow || window is BoringNotchSkyLightWindow else { return }
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        if !(documentView is NSTextView), objc_getAssociatedObject(self, &DriftGuard.key) == nil {
            objc_setAssociatedObject(self, &DriftGuard.key, DriftGuard(self), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

/// Keeps one scroll view from drifting sideways on its own.
private final class DriftGuard: NSObject {
    nonisolated(unsafe) static var key = 0
    /// When the wheel or trackpad last scrolled anything: a change right after is the user's.
    nonisolated(unsafe) static var lastWheel = Date.distantPast
    nonisolated(unsafe) private static var monitor: Any?

    /// Changes larger than this are a deliberate move (scrolling an item into view), not drift.
    private static let drift: CGFloat = 12

    private weak var scroll: NSScrollView?
    private var place: CGFloat = 0
    private var armed = false
    private var correcting = false
    private var observer: NSObjectProtocol?

    init(_ scroll: NSScrollView) {
        self.scroll = scroll
        super.init()
        if Self.monitor == nil {
            Self.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                Self.lastWheel = Date()
                return event
            }
        }
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        // Let the first layout settle; wherever the view is then is its place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, let scroll = self.scroll else { return }
            self.place = scroll.contentView.bounds.origin.x
            self.armed = true
        }
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            self?.changed()
        }
    }

    private func changed() {
        guard armed, !correcting, let scroll else { return }
        let clip = scroll.contentView
        let x = clip.bounds.origin.x
        if Date().timeIntervalSince(Self.lastWheel) < 0.25 || abs(x - place) >= Self.drift {
            place = x
        } else if abs(x - place) > 0.01 {
            correcting = true
            let target = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: place, y: clip.bounds.origin.y), size: clip.bounds.size)).origin
            clip.scroll(to: target)
            scroll.reflectScrolledClipView(clip)
            correcting = false
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
