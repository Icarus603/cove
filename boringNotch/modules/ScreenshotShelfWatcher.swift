//
//  ScreenshotShelfWatcher.swift
//  boringNotch
//
//  Puts every new screenshot the system saves on the shelf, so it never has to be dragged from the floating thumbnail (macOS
//  cancels a thumbnail drag that is still running 3 s after the previous one ended; see CLAUDE.md). The shelf only refers
//  to the file, as it does for anything dropped on it: the screenshot stays where the system saved it.
//

import AppKit
import Defaults

@MainActor
final class ScreenshotShelfWatcher {
    static let shared = ScreenshotShelfWatcher()

    private var query: NSMetadataQuery?
    private var seen = Set<String>()
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// Starts or stops watching to match the setting. Call at launch and whenever the setting changes.
    func apply() {
        if Defaults[.screenshotsToShelf] { start() } else { stop() }
    }

    private func start() {
        guard query == nil else { return }
        let folder = ScreenshotLocation.folder()
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "%K == 1", "kMDItemIsScreenCapture")
        query.searchScopes = [folder.path]
        query.notificationBatchingInterval = 0.2
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rememberExisting() }
            },
            center.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main) { [weak self] note in
                let added = note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem] ?? []
                MainActor.assumeIsolated { self?.take(added) }
            },
        ]
        self.query = query
        query.start()
        Log.notice("screenshots: watching \(folder.path)")
    }

    private func stop() {
        guard let query else { return }
        query.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        self.query = nil
        seen.removeAll()
        Log.notice("screenshots: no longer watching")
    }

    /// What the folder already holds when the watching starts is not new.
    private func rememberExisting() {
        guard let query else { return }
        for case let item as NSMetadataItem in query.results {
            if let path = item.value(forAttribute: NSMetadataItemPathKey) as? String { seen.insert(path) }
        }
    }

    private func take(_ items: [NSMetadataItem]) {
        guard !AppModules.registry.disabledIDs.contains(NotchViews.shelf.id) else { return }
        var added: [ShelfItem] = []
        for item in items {
            guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String, seen.insert(path).inserted else { continue }
            let created = item.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date
            guard ScreenshotLocation.isFresh(created: created) else {
                Log.notice("screenshots: \((path as NSString).lastPathComponent) is not new, left alone")
                continue
            }
            guard let bookmark = try? Bookmark(url: URL(fileURLWithPath: path)) else {
                Log.notice("screenshots: no bookmark could be made for \((path as NSString).lastPathComponent)")
                continue
            }
            added.append(ShelfItem(kind: .file(bookmark: bookmark.data), isTemporary: false))
            Log.notice("screenshots: \((path as NSString).lastPathComponent) put on the shelf")
        }
        ShelfStateViewModel.shared.add(added)
    }
}
