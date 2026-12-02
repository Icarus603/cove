//
//  ModuleIcon.swift
//  boringNotch
//
//  The icon of a module's button. Almost all are SF Symbols; SF Symbols has no Bluetooth rune, so that one is drawn here, as a vector
//  that takes the colour of the text around it, like a symbol does.
//

import SwiftUI

struct ModuleIcon: View {
    /// A module's `systemImage` that asks for the drawn Bluetooth rune instead of an SF Symbol.
    static let bluetooth = "cove.bluetooth"

    let name: String

    var body: some View {
        if name == Self.bluetooth {
            BluetoothRune()
                .stroke(style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
                .frame(width: 6.5, height: 12)
                .accessibilityHidden(true)
        } else {
            Image(systemName: name)
        }
    }
}

/// The Bluetooth rune: a vertical line, with a triangle on each side of it that crosses back over the line.
struct BluetoothRune: Shape {
    func path(in rect: CGRect) -> Path {
        // Corner points on a 11 × 22 grid.
        let points: [(CGFloat, CGFloat)] = [(0, 5.5), (11, 16.5), (5.5, 22), (5.5, 0), (11, 5.5), (0, 16.5)]
        func point(_ p: (CGFloat, CGFloat)) -> CGPoint { CGPoint(x: rect.minX + p.0 / 11 * rect.width, y: rect.minY + p.1 / 22 * rect.height) }
        var path = Path()
        path.move(to: point(points[0]))
        points.dropFirst().forEach { path.addLine(to: point($0)) }
        return path
    }
}
