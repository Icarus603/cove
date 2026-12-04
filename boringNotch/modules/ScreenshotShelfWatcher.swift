//
//  ScreenshotShelfWatcher.swift
//  boringNotch
//
//  The screenshot takeover. While it is on, the system saves screenshots and screen recordings into Cove's own folder, and every
//  file that lands there goes on the shelf as a temporary item: it never reaches the Desktop, and it is deleted when its item
//  leaves the shelf. The floating thumbnail stays (it is switched on if it was off): a thumbnail dragged elsewhere goes there,
//  and one left alone is saved into Cove's folder when it times out, so it ends up on the shelf. The system's own `location` and `show-thumbnail` are kept in Defaults and
//  put back when the setting is turned off or Cove quits (and on the next launch, should Cove have died before that).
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

    private init() {}

    /// Starts or stops the takeover to match the setting. Call at launch and whenever the setting changes.
    func apply() {
        if Defaults[.screenshotsToShelf] { start() } else { stop() }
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
            guard ScreenshotLocation.isSettled(modified: values?.contentModificationDate) else { unsettled = true; continue }
            guard let bookmark = try? Bookmark(url: url) else {
                Log.notice("screenshots: no bookmark could be made for \(url.lastPathComponent)")
                continue
            }
            added.append(ShelfItem(kind: .file(bookmark: bookmark.data), isTemporary: true))
            Log.notice("screenshots: \(url.lastPathComponent) put on the shelf")
        }
        ShelfStateViewModel.shared.add(added)   // already shelved files are skipped there
        if unsettled { scheduleScan() }
    }

    private static func read(_ key: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, domain)
    }

    private static func write(_ key: String, _ value: CFPropertyList?) {
        CFPreferencesSetAppValue(key as CFString, value, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
