//
//  LibraryFileState.swift
//  Shared by the Player and Photos libraries: tells a file that was deleted from one that is only out of reach.
//

import Foundation

enum LibraryFileState {
    /// True when `path` lies in a Trash folder. A bookmark follows a file into the Trash, so a trashed file would otherwise
    /// look like one that was merely moved.
    nonisolated static func isInTrash(_ path: String) -> Bool {
        path.contains("/.Trash/") || path.contains("/.Trashes/") || path.hasSuffix("/.Trash")
    }

    /// True when the volume holding `path` is mounted. A file missing from an unmounted drive may come back; one missing
    /// from a mounted volume is gone.
    nonisolated static func volumeIsMounted(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "Volumes" else { return true }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: "/Volumes/" + parts[1], isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The file is certainly deleted: it is not at `path`, and the volume it was on is there.
    nonisolated static func isDeleted(path: String) -> Bool {
        !FileManager.default.fileExists(atPath: path) && volumeIsMounted(path)
    }
}
