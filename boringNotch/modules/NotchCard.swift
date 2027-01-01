//
//  NotchCard.swift
//  boringNotch
//
//  The one look for the cards in the open notch (Markets, System, Network, the Player's picture) and for the numbers on them.
//

import SwiftUI

/// A card's face: the faint fill, and a hairline that is brightest along the top edge, so the card sits slightly raised
/// like a macOS widget.
struct NotchCardBackground: View {
    var cornerRadius: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.white.opacity(0.07))
            .overlay(NotchCardEdge(cornerRadius: cornerRadius))
    }
}

/// The hairline alone, for a card whose picture reaches its edges: laid over the picture, which would hide it otherwise.
struct NotchCardEdge: View {
    var cornerRadius: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
            .allowsHitTesting(false)
    }
}

/// The accent as a surface, with a hairline that sets it off from the notch however dark the user's colour is.
struct AccentFill<S: InsettableShape>: View {
    let shape: S
    /// Two fills, not a stroke: a stroked capsule grows a tick at each end.
    var body: some View {
        shape.fill(Color.effectiveAccent).overlay(shape.fill(Color.white.opacity(0.35))).overlay(shape.inset(by: 0.75).fill(Color.effectiveAccent))
    }
}

extension View {
    /// A symbol or word on black that is switched on: on the accent, never in it. The user's accent can be nearly black, and the
    /// symbol would vanish just when it means something.
    func onAccent<S: InsettableShape>(_ isOn: Bool, in shape: S) -> some View {
        foregroundStyle(isOn ? Color.onAccent : Color.white.opacity(0.85)).background { if isOn { AccentFill(shape: shape) } }
    }

    func notchCard(cornerRadius: CGFloat = 10) -> some View {
        background(NotchCardBackground(cornerRadius: cornerRadius))
    }
}

extension Font {
    /// Figures on a card: the system face with digits of equal width, so a changing number keeps still.
    static func notchNumber(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}
