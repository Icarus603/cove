//
//  ScreenshotLocation.swift
//  boringNotch
//
//  The pure rules of the screenshot takeover: where Cove's own screenshot folder is and which files in it are ready to go on the shelf.
//  Kept apart from the watcher so scripts/test-screenshots.sh can compile it alone.
//

import Foundation

enum ScreenshotLocation {
    /// The folder the system is pointed at while the takeover is on. Everything in it belongs to the shelf.
    static var managedFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Cove/Screenshots", isDirectory: true)
    }

    /// Hidden names are the system's half-written files; they are never taken.
    static func isCandidate(name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.hasSuffix(".tmp") && !name.hasSuffix(".part")
    }

    /// A file still being written is left for the next look.
    static let settleTime: TimeInterval = 0.6

    static func isSettled(modified: Date?, now: Date = Date()) -> Bool {
        guard let modified else { return false }
        return now.timeIntervalSince(modified) >= settleTime
    }
}
