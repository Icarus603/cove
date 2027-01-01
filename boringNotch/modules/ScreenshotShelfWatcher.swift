//
//  ScreenshotShelfWatcher.swift
//  boringNotch
//
//  The screenshot takeover. While it is on, the system saves screenshots and screen recordings into Cove's own folder, and every
//  file that lands there goes on the shelf as a temporary item: it never reaches the Desktop, and it is deleted when its item
//  leaves the shelf. The floating thumbnail stays (it is switched on if it was off): a thumbnail dragged elsewhere goes there,
//  and one left alone is saved into Cove's folder when it times out, so it ends up on the shelf. The system's own `location` and `show-thumbnail` are kept in Defaults and
//  put back when the setting is turned off or Cove quits (and on the next launch, should Cove have died before that).
//  At launch it also deletes the leftover temporary folders that macOS put into the Trash as "Recovered files" after a restart
//  (the thumbnail's, and any other app's that are empty); nothing else in the Trash is touched.
//  Background: macOS cancels a thumbnail drag that is still running 3 s after the previous one ended (see CLAUDE.md).
//

import AppKit
import Defaults

@MainActor
final class ScreenshotShelfWatcher {
    static let shared = ScreenshotShelfWatcher()

    private static let domain = "com.apple.screencapture" as CFString
    private var source: DispatchSourceFileSystemObject?
    private var pending: Task<Void, Never>?
    private var sweptThisLaunch = false
    private var lastShelved: Date?
    /// How long a fresh screenshot makes the next opening land on the Shelf.
    private static let freshWindow: TimeInterval = 180

    /// True once, right after a screenshot reached the shelf: the user most likely opens the notch to drag it out.
    func consumeFreshScreenshot() -> Bool {
        defer { lastShelved = nil }
        guard let at = lastShelved, Date().timeIntervalSince(at) < Self.freshWindow,
              !ShelfStateViewModel.shared.isEmpty else { return false }
        return true
    }

    private init() {}

    /// Starts or stops the takeover to match the setting. Call at launch and whenever the setting changes.
    func apply() {
        if Defaults[.screenshotsToShelf] { start() } else { stop() }
        if !sweptThisLaunch {
            sweptThisLaunch = true
            deleteRemoved()
            Task.detached(priority: .utility) {
                Self.sweepRecoveredFiles()
                // The system may still be filling the Trash when a login item starts; look once more a little later.
                try? await Task.sleep(for: .seconds(90))
                Self.sweepRecoveredFiles()
            }
        }
    }

    /// Deletes the thumbnail's leftover folders, and any other app's temporary folder left empty, from every "Recovered files"
    /// folder in the Trash, and the folder itself once it holds nothing else. Recovered items that hold files stay.
    nonisolated static func sweepRecoveredFiles() {
        let fm = FileManager.default
        let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        guard let folders = try? fm.contentsOfDirectory(atPath: trash.path) else {
            Log.notice("screenshots: the Trash cannot be read, recovered leftovers left alone")
            return
        }
        for name in folders where ScreenshotLocation.isRecoveredFolder(name: name) {
            let folder = trash.appendingPathComponent(name, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
            var removed = 0
            for item in items {
                let url = folder.appendingPathComponent(item)
                let isLeftover = ScreenshotLocation.isThumbnailLeftover(name: item)
                    || ScreenshotLocation.isEmptyTemporaryLeftover(
                        name: item, contents: (try? fm.contentsOfDirectory(atPath: url.path)) ?? ["?"])
                guard isLeftover else { continue }
                do {
                    try fm.removeItem(at: url)
                    removed += 1
                } catch {
                    Log.error("screenshots: cannot delete \(name)/\(item): \(error.localizedDescription)")
                }
            }
            if removed > 0 { Log.notice("screenshots: deleted \(removed) temporary leftovers from \(name)") }
            if let rest = try? fm.contentsOfDirectory(atPath: folder.path),
               ScreenshotLocation.isEmptyRecoveredFolder(contents: rest) {
                try? fm.removeItem(at: folder)
            }
        }
    }

    /// Puts the system's settings back. Safe to call at any time.
    func restoreSystemSettings() {
        guard Defaults[.screenshotTakenOver] else { return }
        Self.write("location-screenshot", Defaults[.screenshotOriginalLocation] as CFString?)
        if Defaults[.screenshotRecordingTakenOver] {
            Self.write("location-screenrecording", Defaults[.screenshotOriginalRecordingLocation] as CFString?)
            Defaults[.screenshotRecordingTakenOver] = false
        }
        Self.write("show-thumbnail", Defaults[.screenshotOriginalThumbnail].map { $0 as CFBoolean })
        Defaults[.screenshotTakenOver] = false
        Log.notice("screenshots: system settings restored")
    }

    private func start() {
        let folder = ScreenshotLocation.managedFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !Defaults[.screenshotRecordingTakenOver] {
            Defaults[.screenshotOriginalRecordingLocation] = Self.read("location-screenrecording") as? String
            Defaults[.screenshotRecordingTakenOver] = true
        }
        if !Defaults[.screenshotTakenOver] {
            Defaults[.screenshotOriginalLocation] = Self.read("location-screenshot") as? String
            Defaults[.screenshotOriginalThumbnail] = Self.read("show-thumbnail") as? Bool
            Defaults[.screenshotTakenOver] = true
        }
        Self.write("location-screenshot", folder.path as CFString)
        Self.write("location-screenrecording", folder.path as CFString)
        Self.write("show-thumbnail", kCFBooleanTrue)

        guard source == nil else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { Log.error("screenshots: cannot watch \(folder.path)"); return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scheduleScan() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        Log.notice("screenshots: taking over, saving to \(folder.path)")
        scheduleScan()   // whatever was left from before is shelved too
    }

    private func stop() {
        source?.cancel()
        source = nil
        pending?.cancel()
        restoreSystemSettings()
    }

    private func scheduleScan() {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.scan()
        }
    }

    private func scan() {
        let folder = ScreenshotLocation.managedFolder
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])) ?? []
        var added: [ShelfItem] = []
        var unsettled = false
        for url in urls where ScreenshotLocation.isCandidate(name: url.lastPathComponent) {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            if let removed = ScreenshotLocation.removedAt(url) {
                delete(url, after: removed.addingTimeInterval(ScreenshotLocation.handoffTime).timeIntervalSinceNow)
                continue
            }
            guard ScreenshotLocation.isSettled(modified: values?.contentModificationDate) else { unsettled = true; continue }
            guard let bookmark = try? Bookmark(url: url) else {
                Log.notice("screenshots: no bookmark could be made for \(url.lastPathComponent)")
                continue
            }
            added.append(ShelfItem(kind: .file(bookmark: bookmark.data), isTemporary: true))
            Log.notice("screenshots: \(url.lastPathComponent) put on the shelf")
        }
        let before = ShelfStateViewModel.shared.items.count
        ShelfStateViewModel.shared.add(added, screenshots: true)   // already shelved files are skipped there
        if ShelfStateViewModel.shared.items.count > before { lastShelved = Date() }
        if unsettled { scheduleScan() }
    }

    /// Shelves a finished recording. One in Cove's own folder is a temporary item like a screenshot; one in a folder the user chose
    /// stays there when its item is removed.
    func shelve(_ url: URL) {
        guard let bookmark = try? Bookmark(url: url) else { return }
        let before = ShelfStateViewModel.shared.items.count
        ShelfStateViewModel.shared.add([ShelfItem(kind: .file(bookmark: bookmark.data), isTemporary: ScreenshotLocation.isManaged(url))], screenshots: true)
        if ShelfStateViewModel.shared.items.count > before { lastShelved = Date() }
    }

    /// Files dragged off the shelf shortly before Cove last quit. Recordings are kept in this folder with the takeover off too.
    private func deleteRemoved() {
        let urls = [ScreenshotLocation.managedFolder, TemporaryFileStorageService.folder].flatMap {
            FileManager.default.enumerator(at: $0, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        }
        for url in urls {
            guard let removed = ScreenshotLocation.removedAt(url) else { continue }
            delete(url, after: removed.addingTimeInterval(ScreenshotLocation.handoffTime).timeIntervalSinceNow)
        }
    }

    /// Deletes a file that has left the shelf once its time is up, unless it has been put back meanwhile.
    func delete(_ url: URL, after delay: TimeInterval) {
        Task { @MainActor in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard ScreenshotLocation.removedAt(url) != nil else { return }
            TemporaryFileStorageService.shared.removeTemporaryFileIfNeeded(at: url)
        }
    }

    private static func read(_ key: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, domain)
    }

    private static func write(_ key: String, _ value: CFPropertyList?) {
        CFPreferencesSetAppValue(key as CFString, value, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
