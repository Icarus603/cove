//
//  PhotoGrid.swift
//  boringNotch
//
//  The wall of thumbnails: each photo in its own shape, in rows that fill the width; selection, drag to an album, and the right-click menu.
//

import AppKit
import SwiftUI

struct PhotoCell: View {
    let id: Int64
    let size: CGFloat
    /// The cell's width when it is not square (the wall and the notch strip lay photos out in their own shapes).
    var width: CGFloat?
    var isSelected = false
    /// The wall is in selection mode: every photo shows whether it is chosen.
    var selecting = false
    @ObservedObject private var library = PhotoLibrary.shared
    @State private var photo: Photo?
    @State private var image: NSImage?

    /// Rounded like the thumbnails in the notch, a little less so as they get small.
    static func corner(for size: CGFloat) -> CGFloat { min(10, max(4, size * 0.07)) }

    var body: some View {
        ZStack {
            Rectangle().fill(Color.secondary.opacity(0.12))
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else if photo?.isMissing == true {
                VStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.coveWarning)
                    if size > 100 { Text("File missing").font(.system(size: 10)).foregroundStyle(.secondary) }
                }
            }
        }
        .frame(width: width ?? size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Self.corner(for: size), style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Self.corner(for: size), style: .continuous).fill(Color.effectiveAccent.opacity(0.18))
                RoundedRectangle(cornerRadius: Self.corner(for: size), style: .continuous).strokeBorder(Color.effectiveAccent, lineWidth: 3)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.effectiveAccent).padding(4)
            } else if selecting {
                Image(systemName: "circle").font(.system(size: 16)).foregroundStyle(.white.opacity(0.9)).shadow(color: .black.opacity(0.5), radius: 1.5).padding(4)
            }
        }
        .contentShape(Rectangle())
        // Reloads when the id changes (a cell is reused as the list scrolls) or the library changed (a file may have gone missing).
        .task(id: "\(id)-\(library.revision)") {
            guard let loaded = await library.photo(id) else { return }
            guard !Task.isCancelled else { return }
            photo = loaded
            async let watching: Void = library.watch(loaded)
            let made = await library.thumbnail(for: loaded)
            if !Task.isCancelled { image = made }
            await watching
        }
    }
}

/// Lays photos out in order as rows that fill the width, every photo uncropped.
enum PhotoRows {
    struct Item: Identifiable { let id: Int64; let width: CGFloat }
    struct Row: Identifiable {
        let items: [Item]
        let height: CGFloat
        var id: Int64 { items[0].id }
    }

    /// The narrowest and widest shape a cell takes: past these a photo would be too thin to click.
    static let aspectRange: ClosedRange<CGFloat> = 0.2...20
    /// How much taller than asked a row may be stretched to reach the right edge.
    static let stretch: CGFloat = 1.35

    /// `height` is the row height aimed at; each row is scaled so that it ends at the right edge. The last row, and a row left short
    /// by a very wide photo that follows it, keep that height.
    static func layout(_ ids: [Int64], aspects: [Int64: CGFloat], width: CGFloat, height: CGFloat, spacing: CGFloat) -> [Row] {
        var rows: [Row] = []
        var pending: [(id: Int64, aspect: CGFloat)] = []
        var sum: CGFloat = 0

        func fitted(_ count: Int, _ sum: CGFloat) -> CGFloat { max(width - spacing * CGFloat(count - 1), 1) / sum }
        func close(_ rowHeight: CGFloat) {
            rows.append(Row(items: pending.map { Item(id: $0.id, width: $0.aspect * rowHeight) }, height: rowHeight))
            pending = []
            sum = 0
        }

        for id in ids {
            let aspect = min(max(aspects[id] ?? 1, aspectRange.lowerBound), aspectRange.upperBound)
            let with = fitted(pending.count + 1, sum + aspect)
            if with > height {
                pending.append((id, aspect))
                sum += aspect
                continue
            }
            // This photo fills the row. It goes in if that leaves the row nearer the asked height than stopping before it.
            if !pending.isEmpty {
                let without = fitted(pending.count, sum)
                if without - height < height - with {
                    close(without <= height * stretch ? without : height)
                    pending = [(id, aspect)]
                    sum = aspect
                    if fitted(1, sum) <= height { close(fitted(1, sum)) }
                    continue
                }
            }
            pending.append((id, aspect))
            sum += aspect
            close(with)
        }
        if !pending.isEmpty { close(min(height, fitted(pending.count, sum))) }
        return rows
    }
}

struct PhotoGridView: View {
    @ObservedObject var model: PhotoBrowserModel
    @ObservedObject private var library = PhotoLibrary.shared
    @State private var dropTarget: Int64?

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 14
            let rows = PhotoRows.layout(model.ids, aspects: model.aspects, width: max(geo.size.width - inset * 2, 1),
                                        height: model.thumbSize, spacing: Self.spacing)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Self.spacing) {
                    ForEach(rows) { row in
                        HStack(spacing: Self.spacing) {
                            ForEach(row.items) { item in cell(item, height: row.height) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inset).padding(.vertical, 12)
            }
            // A click on empty space clears the selection (the mode stays until Done).
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { model.clearSelection() })
        }
    }

    private static let spacing: CGFloat = 8

    private func cell(_ item: PhotoRows.Item, height: CGFloat) -> some View {
        let id = item.id
        return PhotoCell(id: id, size: height, width: item.width, isSelected: model.selection.contains(id), selecting: model.isSelecting)
            // One click shows the photo; while choosing photos (the Select button) it chooses or un-chooses it, and Shift
            // chooses a range.
            .onTapGesture {
                if model.isSelecting {
                    model.click(id, command: !NSEvent.modifierFlags.contains(.shift), shift: NSEvent.modifierFlags.contains(.shift))
                } else {
                    model.open(id)
                }
            }
            .draggable(dragString(for: id))
            // In an album with its own order, a photo dropped on another goes in front of it.
            .overlay(alignment: .leading) {
                if dropTarget == id { Capsule().fill(Color.effectiveAccent).frame(width: 3).offset(x: -Self.spacing / 2 - 1.5) }
            }
            .dropDestination(for: String.self) { items, _ in
                drop(items, before: id)
            } isTargeted: { targeted in
                if targeted { dropTarget = id } else if dropTarget == id { dropTarget = nil }
            }
            .contextMenu { PhotoMenu(model: model, id: id) }
    }

    /// A photo dropped on another goes in front of it, in an album that keeps its own order.
    private func drop(_ items: [String], before target: Int64) -> Bool {
        defer { dropTarget = nil }
        guard model.canArrange, let text = items.first(where: { $0.hasPrefix(Self.dragPrefix) }) else { return false }
        let ids = Set(text.dropFirst(Self.dragPrefix.count).split(separator: ",").compactMap { Int64($0) })
        guard !ids.isEmpty else { return false }
        model.moveInAlbum(ids, .before(target))
        return true
    }

    static let dragPrefix = "cove-photos:"

    /// What is dragged (to an album in the sidebar, or to another photo): the ids of the selection, or of this photo alone.
    private func dragString(for id: Int64) -> String {
        Self.dragPrefix + model.targets(for: id).map(String.init).joined(separator: ",")
    }
}

/// The right-click menu of a photo (or of the whole selection when it is part of it).
struct PhotoMenu: View {
    @ObservedObject var model: PhotoBrowserModel
    let id: Int64
    @ObservedObject private var library = PhotoLibrary.shared

    var body: some View {
        let targets = model.targets(for: id)
        Button { model.open(id) } label: { Label("Open", systemImage: "photo") }
        if targets.count == 1 { Button { model.edit(id) } label: { Label("Edit…", systemImage: "slider.horizontal.3") } }
        Divider()
        Menu {
            Button { model.newAlbum(named: "", with: targets) } label: { Label("New album…", systemImage: "plus") }
            if !library.albums.isEmpty { Divider() }
            ForEach(library.albums) { album in
                if case .album(let current) = model.scope, current == album.id { EmptyView() } else {
                    Button(album.name) { model.addToAlbum(album.id, photos: targets) }
                }
            }
        } label: { Label("Add to album", systemImage: "rectangle.stack.badge.plus") }
        if model.canArrange {
            Menu {
                Button { model.moveInAlbum(Set(targets), .start) } label: { Label("Move to the start", systemImage: "arrow.up.to.line") }
                Button { model.moveInAlbum(Set(targets), .earlier) } label: { Label("Move earlier", systemImage: "arrow.up") }
                Button { model.moveInAlbum(Set(targets), .later) } label: { Label("Move later", systemImage: "arrow.down") }
                Button { model.moveInAlbum(Set(targets), .end) } label: { Label("Move to the end", systemImage: "arrow.down.to.line") }
            } label: { Label("Arrange", systemImage: "arrow.up.arrow.down") }
        }
        if case .album = model.scope {
            Button { model.removeTargets(targets) } label: { Label("Remove from album", systemImage: "minus.circle") }
        }
        Divider()
        Button { reveal(targets) } label: { Label("Show in Finder", systemImage: "folder") }
        if case .all = model.scope {
            Button(role: .destructive) { model.removeTargets(targets) } label: { Label("Remove from library", systemImage: "trash") }
        }
    }

    private func reveal(_ targets: [Int64]) {
        Task {
            let photos = await library.photos(targets)
            NSWorkspace.shared.activateFileViewerSelecting(photos.map(\.url))
        }
    }
}
