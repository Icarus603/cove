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

    static func isManaged(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(managedFolder.standardizedFileURL.path + "/")
    }

    /// How long a file dragged off the shelf is kept: the receiving app may read it well after the drop.
    static let handoffTime: TimeInterval = 300

    /// A file that left the shelf but is still on disk carries the time it left, so that no later look, in this run or the
    /// next, puts it back.
    private static let removedAttribute = "app.cove.shelf.removed"

    static func markRemoved(_ url: URL, at date: Date = Date()) {
        var stamp = date.timeIntervalSince1970
        setxattr(url.path, removedAttribute, &stamp, MemoryLayout<TimeInterval>.size, 0, 0)
    }

    static func unmarkRemoved(_ url: URL) {
        removexattr(url.path, removedAttribute, 0)
    }

    static func removedAt(_ url: URL) -> Date? {
        var stamp: TimeInterval = 0
        let size = MemoryLayout<TimeInterval>.size
        guard getxattr(url.path, removedAttribute, &stamp, size, 0, 0) == size else { return nil }
        return Date(timeIntervalSince1970: stamp)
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

    /// At start-up macOS moves temporary items nobody cleaned up into the Trash, in a folder named "Recovered files"
    /// ("Recovered files 2", … when one is already there).
    static func isRecoveredFolder(name: String) -> Bool {
        name == "Recovered files" || name.hasPrefix("Recovered files ")
    }

    /// The floating thumbnail writes each capture into its own temporary folder first; a thumbnail dragged away often
    /// leaves that folder behind, and it ends up in "Recovered files" after the next restart.
    static func isThumbnailLeftover(name: String) -> Bool {
        name.hasPrefix("NSIRD_screencaptureui_")
    }

    /// Any app's temporary folder (`NSIRD_<app>_XXXXXX`, e.g. xcodebuild or swift-test) left with nothing in it is a leftover too;
    /// one that still holds files is kept.
    static func isEmptyTemporaryLeftover(name: String, contents: [String]) -> Bool {
        name.hasPrefix("NSIRD_") && isEmptyRecoveredFolder(contents: contents)
    }

    /// A "Recovered files" folder is removed once nothing but Finder's own files is left in it.
    static func isEmptyRecoveredFolder(contents: [String]) -> Bool {
        contents.allSatisfy { $0 == ".DS_Store" || $0 == ".localized" }
    }
}
