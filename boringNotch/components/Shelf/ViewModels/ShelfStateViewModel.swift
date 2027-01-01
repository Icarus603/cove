//
//  ShelfStateViewModel.swift
//  boringNotch
//
//  Created by Alexander on 2025-10-09.

import Foundation
import AppKit

@MainActor
final class ShelfStateViewModel: ObservableObject {
    static let shared = ShelfStateViewModel()

    @Published private(set) var items: [ShelfItem] = [] {
        didSet { ShelfPersistenceService.shared.save(items) }
    }

    @Published var isLoading: Bool = false

    var isEmpty: Bool { items.isEmpty }

    // Queue for deferred bookmark updates to avoid publishing during view updates
    private var pendingBookmarkUpdates: [ShelfItem.ID: Data] = [:]
    private var updateTask: Task<Void, Never>?

    private init() {
        items = ShelfPersistenceService.shared.load()
    }


    /// The batch screenshots last went into, and when; a capture arriving soon after joins it instead of opening a group of one.
    private var screenshotBatch: (id: UUID, last: Date)?
    private static let screenshotRun: TimeInterval = 120

    /// Shelves `newItems` as one batch at the top, sorted by name; items already on the shelf are skipped.
    /// - Parameter screenshots: the items are captures; while the newest batch is the previous captures' and the last of them came
    ///   less than two minutes ago, they join that batch.
    func add(_ newItems: [ShelfItem], screenshots: Bool = false) {
        var seen = Set(items.map(\.identityKey))
        var batch = newItems.filter { seen.insert($0.identityKey).inserted }
        guard !batch.isEmpty else { return }
        // A file dragged back in stays.
        for url in batch.compactMap(\.URL) where url.isFileURL { ScreenshotLocation.unmarkRemoved(url) }
        let now = Date()
        var rest = items
        var id = UUID()
        var stamp = now
        if screenshots, let run = screenshotBatch, now.timeIntervalSince(run.last) < Self.screenshotRun,
           let top = rest.first, top.batch == run.id {
            id = run.id
            stamp = top.addedAt ?? now
            let joined = rest.prefix { $0.batch == run.id }
            batch += joined
            rest.removeFirst(joined.count)
        }
        if screenshots { screenshotBatch = (id, now) }
        for index in batch.indices {
            batch[index].batch = id
            batch[index].addedAt = stamp
        }
        batch.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        items = batch + rest
    }

    /// - Parameter handedOff: the file was just dragged out; its temporary copy is kept for a while for the receiving app.
    func remove(_ item: ShelfItem, handedOff: Bool = false) {
        if handedOff, let url = item.URL, url.isFileURL, item.isTemporary || ScreenshotLocation.isManaged(url) {
            ScreenshotLocation.markRemoved(url)
            ScreenshotShelfWatcher.shared.delete(url, after: ScreenshotLocation.handoffTime)
        } else if !handedOff {
            item.cleanupStoredData()
        }
        items.removeAll { $0.id == item.id }
    }

    /// Moves a file to the Trash and takes it off the shelf. Its items are looked up first: a bookmark follows its file into the
    /// Trash, so afterwards the item would still look valid.
    func trash(_ url: URL) {
        let path = url.standardizedFileURL.path
        let shelved = Set(items.filter { $0.URL?.isFileURL == true && $0.URL?.standardizedFileURL.path == path }.map(\.id))
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            Log.error("shelf: cannot move \(url.lastPathComponent) to the Trash: \(error.localizedDescription)")
            return
        }
        items.removeAll { shelved.contains($0.id) }
        Log.notice("shelf: \(url.lastPathComponent) moved to the Trash, \(shelved.count) items removed")
    }

    func updateBookmark(for item: ShelfItem, bookmark: Data) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        if case .file = items[idx].kind {
            items[idx].kind = .file(bookmark: bookmark)
        }
    }

    private func scheduleDeferredBookmarkUpdate(for item: ShelfItem, bookmark: Data) {
        pendingBookmarkUpdates[item.id] = bookmark
        
        // Cancel existing task and schedule a new one
        updateTask?.cancel()
        updateTask = Task { @MainActor [weak self] in
            await Task.yield()
            
            guard let self = self else { return }
            
            for (itemID, bookmarkData) in self.pendingBookmarkUpdates {
                if let idx = self.items.firstIndex(where: { $0.id == itemID }),
                   case .file = self.items[idx].kind {
                    self.items[idx].kind = .file(bookmark: bookmarkData)
                }
            }
            
            self.pendingBookmarkUpdates.removeAll()
        }
    }


    func load(_ providers: [NSItemProvider]) {
        guard !providers.isEmpty else { return }
        isLoading = true
        Task { [weak self] in
            let dropped = await ShelfDropService.items(from: providers)
            await MainActor.run {
                self?.add(dropped)
                self?.isLoading = false
            }
        }
    }

    func cleanupInvalidItems() {
        Task { [weak self] in
            guard let self else { return }
            // Only the items found invalid go: an item dropped while this runs is not in `invalid`, and rewriting the whole
            // list from the snapshot would take it away again.
            var invalid: [ShelfItem] = []
            for item in self.items {
                guard case .file(let data) = item.kind else { continue }
                let bookmark = Bookmark(data: data)
                if await !bookmark.validate() || bookmark.resolveURL().map({ LibraryFileState.isInTrash($0.path) }) == true { invalid.append(item) }
            }
            await MainActor.run {
                guard !invalid.isEmpty else { return }
                for item in invalid { item.cleanupStoredData() }
                let gone = Set(invalid.map(\.id))
                Log.notice("shelf: \(gone.count) items whose files are gone were removed")
                self.items.removeAll { gone.contains($0.id) }
            }
        }
    }


    func resolveFileURL(for item: ShelfItem) -> URL? {
        guard case .file(let bookmarkData) = item.kind else { return nil }
        let bookmark = Bookmark(data: bookmarkData)
        let result = bookmark.resolve()
        if let refreshed = result.refreshedData, refreshed != bookmarkData {
            Log.debug("Bookmark for \(item) stale; refreshing")
            scheduleDeferredBookmarkUpdate(for: item, bookmark: refreshed)
        }
        return result.url
    }

    func resolveAndUpdateBookmark(for item: ShelfItem) -> URL? {
        guard case .file(let bookmarkData) = item.kind else { return nil }
        let bookmark = Bookmark(data: bookmarkData)
        let result = bookmark.resolve()
        if let refreshed = result.refreshedData, refreshed != bookmarkData {
            Log.debug("Bookmark for \(item) stale; refreshing")
            updateBookmark(for: item, bookmark: refreshed)
        }
        return result.url
    }

    func resolveFileURLs(for items: [ShelfItem]) -> [URL] {
        var urls: [URL] = []
        for it in items {
            if let u = resolveFileURL(for: it) { urls.append(u) }
        }
        return urls
    }
}
