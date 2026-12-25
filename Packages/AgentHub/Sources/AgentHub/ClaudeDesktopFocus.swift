import Foundation

/// Which Claude Desktop session (the Code tab) is on screen.
///
/// Claude Desktop's window title is always "Claude", whichever session is open, so the window cannot tell sessions apart. What does:
/// Claude Desktop stamps `lastFocusedAt` into a session's `local_<id>.json` when the session gains focus (opening it from the sidebar,
/// or coming back to the app with it showing). It stamps nothing when a session loses focus, so the session on screen is the one with
/// the newest stamp. (Measured by switching sessions and watching the files: the stamp moved to the session switched to, and to the
/// session on screen when the app was brought back to the front.)
///
/// There can be several Claude Desktops, each with a session of its own on screen. Their folders are read together, and a stamp made while
/// another Claude Desktop was in front does not count against this one (`FrontAppLog`). That also covers the seconds between coming back
/// to an app and its stamp: until then its own last stamp still stands.
///
/// This is one host adapter. The contract is the same for all of them: yes, no, or can't tell. "Can't tell" falls back to the coarse
/// answer (the host app is in front) and never guesses.
final class ClaudeDesktopFocusIndex: @unchecked Sendable {
    /// `claude-code-sessions` in the data folder of every Claude Desktop, whatever that folder is called.
    static func allRoots() -> [URL] {
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)) ?? []
        return folders.map { $0.appendingPathComponent("claude-code-sessions", isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static let shared = ClaudeDesktopFocusIndex(roots: allRoots, frontApp: { FrontAppLog.shared.app(at: $0) })

    private struct Entry {
        var id: String
        var modified: Date
        var focusedAt: Int64?
    }

    private let roots: () -> [URL]
    /// The app in front at a time, nil when not known.
    private let frontApp: (Int64) -> String?
    private let minInterval: TimeInterval
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var lastScan = Date.distantPast
    /// The last stamps seen of each session: one Claude Desktop's stamp replaces another's in the file.
    private var history: [String: [Int64]] = [:]
    private var hosts: [String: String] = [:]

    /// - `minInterval`: scans closer together than this reuse the last one, so a burst of checks costs one.
    init(roots: @escaping () -> [URL], minInterval: TimeInterval = 0.25, frontApp: @escaping (Int64) -> String? = { _ in nil }) {
        self.roots = roots
        self.minInterval = minInterval
        self.frontApp = frontApp
    }

    convenience init(root: URL, minInterval: TimeInterval = 0.25) {
        self.init(roots: { [root] }, minInterval: minInterval)
    }

    /// Whether `hostSessionId` (`local_<uuid>`) is the session on screen in the Claude Desktop `app`: `true` it is, `false` another one
    /// is, `nil` can't tell (its file is missing or carries no stamp).
    func isDisplayed(hostSessionId: String, in app: String = AppState.claudeDesktopBundleId) -> Bool? {
        let app = app.lowercased()
        let stamps = focusStamps()
        guard stamps[hostSessionId] != nil else { return nil }
        lock.lock()
        let hosts = self.hosts
        lock.unlock()
        var own: [String: Int64] = [:]
        for (id, times) in stamps {
            own[id] = times.filter { time in
                guard let front = frontApp(time) else { return id == hostSessionId || (hosts[id] ?? app) == app }
                return front == app || !ClaudeDesktopApp.isInstance(front)
            }.max()
        }
        // Only ever focused in another Claude Desktop.
        guard own[hostSessionId] != nil else { return false }
        return Self.isDisplayed(hostSessionId, in: own)
    }

    /// Which Claude Desktop runs each session Cove knows, by `local_<uuid>`: decides about stamps from a time when the app in front is not
    /// known, such as before Cove was opened.
    func setHosts(_ hosts: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        self.hosts = hosts.mapValues { $0.lowercased() }
    }

    /// Reads the stamps now, off the main thread, so they are known before another Claude Desktop replaces them.
    func refresh() {
        DispatchQueue.global(qos: .utility).async { _ = self.focusStamps() }
    }

    /// The decision itself, apart from the files: the newest stamp is the session on screen.
    static func isDisplayed(_ id: String, in focus: [String: Int64]) -> Bool? {
        guard let own = focus[id], let newest = focus.values.max() else { return nil }
        return own >= newest
    }

    /// Every session's `lastFocusedAt` stamps (milliseconds) seen lately, by `local_<uuid>`.
    private func focusStamps() -> [String: [Int64]] {
        lock.lock()
        defer { lock.unlock() }
        if Date().timeIntervalSince(lastScan) >= minInterval {
            scan()
            lastScan = Date()
        }
        // One session can have a file per account; until they are brought in step the copies differ.
        var present = Set<String>()
        for entry in entries.values {
            guard let focusedAt = entry.focusedAt else { continue }
            present.insert(entry.id)
            var times = history[entry.id] ?? []
            guard !times.contains(focusedAt) else { continue }
            times.append(focusedAt)
            history[entry.id] = Array(times.sorted().suffix(8))
        }
        history = history.filter { present.contains($0.key) }
        return history
    }

    /// Walks the session folder and reads only the files that changed since the last walk (by modification time).
    private func scan() {
        var seen = Set<String>()
        for root in roots() { scan(root, seen: &seen) }
        entries = entries.filter { seen.contains($0.key) }
    }

    private func scan(_ root: URL, seen: inout Set<String>) {
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return }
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
