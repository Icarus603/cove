import Foundation

/// Which Claude Desktop session (the Code tab) is on screen.
///
/// Claude Desktop's window title is always "Claude", whichever session is open, so the window cannot tell sessions apart. What does:
/// Claude Desktop stamps `lastFocusedAt` into a session's `local_<id>.json` when the session gains focus (opening it from the sidebar,
/// or coming back to the app with it showing). It stamps nothing when a session loses focus, so the session on screen is the one with
/// the newest stamp. (Measured by switching sessions and watching the files: the stamp moved to the session switched to, and to the
/// session on screen when the app was brought back to the front.)
///
/// This is one host adapter. The contract is the same for all of them: yes, no, or can't tell. "Can't tell" falls back to the coarse
/// answer (the host app is in front) and never guesses.
final class ClaudeDesktopFocusIndex: @unchecked Sendable {
    /// `~/Library/Application Support/Claude/claude-code-sessions`.
    static let defaultRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)

    static let shared = ClaudeDesktopFocusIndex(root: defaultRoot)

    private struct Entry {
        var id: String
        var modified: Date
        var focusedAt: Int64?
    }

    private let root: URL
    private let minInterval: TimeInterval
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var lastScan = Date.distantPast

    /// - `minInterval`: scans closer together than this reuse the last one, so a burst of checks costs one.
    init(root: URL, minInterval: TimeInterval = 0.25) {
        self.root = root
        self.minInterval = minInterval
    }

    /// Whether `hostSessionId` (`local_<uuid>`) is the session on screen: `true` it is, `false` another one is, `nil` can't tell
    /// (its file is missing or carries no stamp).
    func isDisplayed(hostSessionId: String) -> Bool? {
        Self.isDisplayed(hostSessionId, in: focusTimes())
    }

    /// The decision itself, apart from the files: the newest stamp is the session on screen.
    static func isDisplayed(_ id: String, in focus: [String: Int64]) -> Bool? {
        guard let own = focus[id], let newest = focus.values.max() else { return nil }
        return own >= newest
    }

    /// Every session's `lastFocusedAt` (milliseconds), by `local_<uuid>`.
    func focusTimes() -> [String: Int64] {
        lock.lock()
        defer { lock.unlock() }
        if Date().timeIntervalSince(lastScan) >= minInterval {
            scan()
            lastScan = Date()
        }
        var result: [String: Int64] = [:]
        for entry in entries.values {
            if let focusedAt = entry.focusedAt { result[entry.id] = focusedAt }
        }
        return result
    }

    /// Walks the session folder and reads only the files that changed since the last walk (by modification time).
    private func scan() {
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles]
        ) else {
            entries = [:]
            return
        }
        var seen = Set<String>()
        for case let url as URL in walker {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
            if values?.isDirectory == true {
                // A session's own folder (transcripts and the like) holds no other sessions.
                if name.hasPrefix("local_") { walker.skipDescendants() }
                continue
            }
            guard name.hasPrefix("local_"), url.pathExtension == "json" else { continue }
            let path = url.path
            let modified = values?.contentModificationDate ?? .distantPast
            seen.insert(path)
            if let known = entries[path], known.modified == modified { continue }
            // A file caught half written does not parse: keep what was known and look again next time.
            guard case .stamp(let focusedAt) = Self.read(url) else { continue }
            entries[path] = Entry(id: url.deletingPathExtension().lastPathComponent, modified: modified, focusedAt: focusedAt)
        }
        entries = entries.filter { seen.contains($0.key) }
    }

    private enum Read {
        /// Not JSON (yet).
        case unreadable
        /// JSON, with the stamp if it has one.
        case stamp(Int64?)
    }

    private static func read(_ url: URL) -> Read {
        guard let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unreadable }
        return .stamp((json["lastFocusedAt"] as? NSNumber)?.int64Value)
    }
}
