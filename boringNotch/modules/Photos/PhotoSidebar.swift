//
//  PhotoSidebar.swift
//  boringNotch
//
//  The left column of the photo window: All Photos, then the albums. Albums are renamed in place, deleted from the
//  context menu, and accept photos dragged onto them.
//

import AppKit
import SwiftUI

struct PhotoSidebar: View {
    @ObservedObject var model: PhotoBrowserModel
    @ObservedObject private var library = PhotoLibrary.shared
    @State private var renaming: Int64?
    @State private var renameText = ""
    @State private var creating = false
    @State private var newName = ""
    @State private var deleting: Album?
    @State private var dropTarget: Int64?
    /// The album being dragged to a new place, and where every row is on screen, to know which one the pointer is over.
    @State private var draggingAlbum: Int64?
    @State private var rowFrames: [Int64: CGRect] = [:]
    @State private var lastSwap = Date.distantPast


    var body: some View {
        List {
            Section("Library") {
                AccentSidebarRow(selected: model.scope == .all, action: { model.scope = .all }) {
                    SidebarRowLabel(title: String(localized: "All Photos"), symbol: "photo.on.rectangle", count: library.photoCount, selected: model.scope == .all)
                }
            }
            Section("Albums") {
                ForEach(library.albums) { album in
                    albumRow(album)
                }

                if library.albums.isEmpty && !creating {
                    Text("No albums yet. Select photos and choose Add to album, or pick an album when adding.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(nil).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 4)
                }
                if creating {
                    HStack {
                        Image(systemName: "rectangle.stack").foregroundStyle(Color.effectiveAccent).frame(width: 18)
                        TextField("Album name", text: $newName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { commitNew() }
                            .onExitCommand { creating = false }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .tint(Color.effectiveAccent)
        .safeAreaInset(edge: .bottom) {
            Button { newName = ""; creating = true } label: { Label("New Album", systemImage: "plus") }
                .buttonStyle(.plain)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog(deleting.map { String(localized: "Delete the album “\($0.name)”?") } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete Album", role: .destructive) {
                if let album = deleting {
                    if model.scope == .album(album.id) { model.scope = .all }
                    Task { await library.deleteAlbum(album.id) }
                }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("The photos stay in your library and on your disk.")
        }
    }

    @ViewBuilder
    private func albumRow(_ album: Album) -> some View {
        let isTarget = dropTarget == album.id
        let selected = model.scope == .album(album.id)
        Group {
            if renaming == album.id {
                HStack {
                    Image(systemName: "rectangle.stack").foregroundStyle(Color.effectiveAccent).frame(width: 18)
                    TextField("Album name", text: $renameText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commitRename(album) }
                        .onExitCommand { renaming = nil }
                }
            } else {
                AccentSidebarRow(selected: selected, highlighted: isTarget, action: { model.scope = .album(album.id) }) {
                    SidebarRowLabel(title: album.name, symbol: "rectangle.stack", count: album.count, selected: selected)
                }
            }
        }
        .opacity(draggingAlbum == album.id ? 0.55 : 1)
        .background(GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            Color.clear
                .onAppear { rowFrames[album.id] = frame }
                .onChange(of: frame) { _, frame in rowFrames[album.id] = frame }
        })
        // Dragging is read from the mouse itself, so a three-finger drag, which arrives as mouse presses and drags, works like any other.
        .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { value in dragAlbum(album.id, at: value.location) }
            .onEnded { _ in endAlbumDrag() })
        .dropDestination(for: String.self) { items, _ in drop(items, on: album) } isTargeted: { targeted in
            if targeted { dropTarget = album.id } else if dropTarget == album.id { dropTarget = nil }
        }
        .contextMenu {
            Button("Rename") { renameText = album.name; renaming = album.id }
            Button("Delete…", role: .destructive) { deleting = album }
        }
    }

    private func dragAlbum(_ id: Int64, at point: CGPoint) {
        if draggingAlbum == nil { draggingAlbum = id }
        guard draggingAlbum == id, Date().timeIntervalSince(lastSwap) > 0.12,
              let target = rowFrames.first(where: { $0.key != id && $0.value.minY <= point.y && point.y < $0.value.maxY })?.key else { return }
        lastSwap = Date()
        withAnimation(.snappy(duration: 0.18)) { library.moveAlbumLive(id, onto: target) }
    }

    private func endAlbumDrag() {
        guard draggingAlbum != nil else { return }
        draggingAlbum = nil
        Task { await library.saveAlbumOrder() }
    }

    private func commitRename(_ album: Album) {
        let name = renameText
        renaming = nil
        Task { await library.renameAlbum(album.id, to: name) }
    }

    private func commitNew() {
        let name = newName
        creating = false
        Task {
            if let album = await library.createAlbum(named: name) { model.scope = .album(album.id) }
        }
    }

    /// Photos dragged from the grid (they carry their ids as text).
    private func drop(_ items: [String], on album: Album) -> Bool {
        defer { dropTarget = nil }
        guard let text = items.first(where: { $0.hasPrefix(PhotoGridView.dragPrefix) }) else { return false }
        let ids = text.dropFirst(PhotoGridView.dragPrefix.count).split(separator: ",").compactMap { Int64($0) }
        guard !ids.isEmpty else { return false }
        model.addToAlbum(album.id, photos: ids)
        return true
    }
}
