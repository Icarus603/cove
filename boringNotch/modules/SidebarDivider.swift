//
//  SidebarDivider.swift
//  boringNotch
//
//  The sidebar of a window laid out by hand has a width of its own, within a range it cannot leave: it cannot be folded away
//  (there is no button to bring it back), and it cannot be squeezed until its words are gone.
//

import AppKit
import SwiftUI

/// The line between the sidebar and the page, which can be dragged to change the sidebar's width (190 to 300 pt, as in the Player
/// library window). The pointer shows it can be moved while it is over the line.
struct SidebarDivider: View {
    @Binding var width: Double
    @State private var startWidth: Double?
    @State private var hovering = false
    static let range: ClosedRange<Double> = 190...300

    var body: some View {
        Divider()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        hovering = inside
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = startWidth ?? width
                            startWidth = start
                            width = min(max(start + drag.translation.width, Self.range.lowerBound), Self.range.upperBound)
                        }
                        .onEnded { _ in startWidth = nil })
            }
            .onDisappear { if hovering { NSCursor.pop(); hovering = false } }
    }
}

extension View {
    /// The sidebar's material behind the whole column, and over the title bar's band along the top: rows that scroll up are hidden
    /// there, instead of passing under the window buttons and their text. In full screen there is no title bar, and no band.
    func sidebarBackground() -> some View {
        self
            .background(VisualEffectView(material: .sidebar, blendingMode: .behindWindow).ignoresSafeArea())
            .overlay(alignment: .top) {
                TitleBarBand()
                    .frame(height: ImmersiveChrome.titleBarBand)
                    .ignoresSafeArea(.container, edges: .top)
                    .allowsHitTesting(false)
            }
    }
}

private struct TitleBarBand: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleBarBandView { TitleBarBandView() }
    func updateNSView(_ view: TitleBarBandView, context: Context) {}
}

/// The sidebar material, hidden while its window is full screen.
private final class TitleBarBandView: NSVisualEffectView {
    init() {
        super.init(frame: .zero)
        material = .sidebar
        blendingMode = .behindWindow
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window else { return }
        center.addObserver(self, selector: #selector(enteringFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
        center.addObserver(self, selector: #selector(leavingFullScreen), name: NSWindow.willExitFullScreenNotification, object: window)
        isHidden = window.styleMask.contains(.fullScreen)
    }

    @objc private func enteringFullScreen() { isHidden = true }
    @objc private func leavingFullScreen() { isHidden = false }
}
