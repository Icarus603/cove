//
//  PhotoWindow.swift
//  boringNotch
//
//  The photo library in a window of its own: sidebar, thumbnail wall, toolbar and viewer. Cove normally lives in the menu
//  bar without a Dock icon; while a real window is open it needs one, and gives it up when the last one closes.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Keeps the app in "regular" mode (Dock icon, menu bar) while any of its real windows is open.
@MainActor
enum AppActivation {
    private static var open: Set<String> = []
    static var hasOpenWindows: Bool { !open.isEmpty }

    static func windowOpened(_ name: String) {
        open.insert(name)
        NSApp.setActivationPolicy(.regular)
    }

    static func windowClosed(_ name: String) {
        open.remove(name)
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

private final class PhotoLibraryWindow: NSWindow {
    let browser = PhotoBrowserModel()

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           styleMask.contains(.fullScreen), attachedSheet == nil, browser.editing == nil,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if !event.isARepeat { toggleFullScreen(nil) }
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class PhotoWindowController: NSObject, NSWindowDelegate {
    static let shared = PhotoWindowController()
    static let requestNotification = Notification.Name("CovePhotoWindowRequest")

    private(set) var window: NSWindow?
    /// Where the window should go when it opens (set by the notch tab); consumed by the window's view.
    var pending: (scope: PhotoScope, photo: Int64?)?

    func show(scope: PhotoScope = .all, photo: Int64? = nil) {
        pending = (scope, photo)
        if window == nil {
            // The sidebar is laid out by hand (a system split view would put its own button in the toolbar); the title bar is the
            // shared immersive one (see ImmersiveChrome).
            let window = PhotoLibraryWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            ImmersiveChrome.configure(window, toolbarIdentifier: "CovePhotoToolbar")
            window.title = String(localized: "Photos")
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
            window.identifier = NSUserInterfaceItemIdentifier("CovePhotoWindow")
            let hosting = NSHostingController(rootView: PhotoWindowView(model: window.browser).coveAccent())
            hosting.sizingOptions = []
            window.contentViewController = hosting
            window.delegate = self
            if !window.setFrameUsingName("CovePhotoWindow") { window.center() }
            window.setFrameAutosaveName("CovePhotoWindow")
            self.window = window
            // The view may already have opened a photo, so this applies whichever minimum it asked for.
            growToMinimum()
        }
        AppActivation.windowOpened("photos")
        PhotoLibrary.shared.prepareLargePhotos()
        AppDelegate.current?.closeNotchEverywhere()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: Self.requestNotification, object: nil)
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    static let librarySize = NSSize(width: 820, height: 520)
    /// A photo on its own can be looked at in a much smaller window than the library needs.
    private static let viewerSize = NSSize(width: 420, height: 300)
    /// Held here and not in `window.minSize`, which the hosting controller clears at every layout.
    private var minimumSize = librarySize

    /// Sets how small the window may be, and grows a window that is smaller than that.
    func setViewerOnly(_ viewerOnly: Bool) {
        minimumSize = viewerOnly ? Self.viewerSize : Self.librarySize
        growToMinimum()
    }

    private func growToMinimum() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        var frame = window.frame
        let size = NSSize(width: max(frame.width, minimumSize.width), height: max(frame.height, minimumSize.height))
        guard size != frame.size else { return }
        frame.origin.y -= size.height - frame.height
        frame.size = size
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true, animate: true)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(frameSize.width, minimumSize.width), height: max(frameSize.height, minimumSize.height))
    }

    func windowWillEnterFullScreen(_ notification: Notification) { ImmersiveChrome.willEnterFullScreen(window) }
    func windowWillExitFullScreen(_ notification: Notification) { ImmersiveChrome.willExitFullScreen(window) }
    func windowDidExitFullScreen(_ notification: Notification) { ImmersiveChrome.didExitFullScreen(window) }

    func consumePending() -> (scope: PhotoScope, photo: Int64?)? {
        defer { pending = nil }
        return pending
    }

    /// Decoded pictures held for quick paging: hundreds of megabytes that nothing shows once the window is gone.
    static func releaseDecodedPictures(library: PhotoLibrary = .shared) {
        PhotoImageCache.shared.clear()
        PhotoZoomController.releaseDecoded()
        library.thumbnails.releaseMemory()
    }

    func windowWillClose(_ notification: Notification) {
        AppActivation.windowClosed("photos")
        minimumSize = Self.librarySize
        Self.releaseDecodedPictures()
        // Let go of the window (and with it the view, its model and the slideshow timer) once this call has returned.
        DispatchQueue.main.async { [weak self] in self?.window = nil }
    }
}

enum PhotoActions {
    /// The open panel for photo files and folders. The notch is kept open while it is up.
    @MainActor
    static func chooseFilesToAdd() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Add to Photos")
        panel.prompt = String(localized: "Add")
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = PhotoFormats.contentTypes
        let chooser = AddToAlbumChooser(albums: PhotoLibrary.shared.albums)
        panel.accessoryView = chooser.view
        panel.isAccessoryViewDisclosed = true
        SharingStateManager.shared.beginInteraction()
        NSApp.activate(ignoringOtherApps: true)
        panel.presentAboveNotch()
        panel.begin { response in
            SharingStateManager.shared.endInteraction()
            guard response == .OK else { return }
            let urls = panel.urls
            let destination = chooser.destination
            Task { @MainActor in
                var summary = await PhotoLibrary.shared.importURLs(urls)
                PhotoLibrary.shared.prepareLargePhotos()
                if let note = await PhotoLibrary.shared.file(summary, into: destination) {
                    summary.albumNote = note
                    PhotoLibrary.shared.lastSummary = summary
                }
                AddToAlbumChooser.remember(destination)
            }
        }
    }
}

struct PhotoWindowView: View {
    /// Set by the screenshot harness only.
    nonisolated(unsafe) static var debugSelectAll = false
    @StateObject private var model: PhotoBrowserModel

    init(model: PhotoBrowserModel? = nil) {
        _model = StateObject(wrappedValue: model ?? PhotoBrowserModel())
    }

    @ObservedObject private var library = PhotoLibrary.shared
    @State private var confirmRemove = false
    @State private var confirmRemoveFromAlbum = false
    /// The sidebar can be made narrower or wider (the same range as the Player library window), and stays as it was left.
    @AppStorage("photos.sidebarWidth") private var sidebarWidth: Double = 220

    var body: some View {
        // The library is laid over a clear ground, so that its minimum size does not become the size of the viewer: an open photo
        // is as big as the window.
        Color.clear.overlay(alignment: .topLeading) { libraryView }
        // An open photo covers the whole window, sidebar and title bar included: it is a picture, not a page with a picture on it.
        .overlay {
            if model.viewing != nil { PhotoViewer(model: model).ignoresSafeArea().transition(.opacity) }
        }
        .overlay {
            if let id = model.editing { PhotoEditorHost(model: model, photoID: id).ignoresSafeArea().transition(.opacity) }
        }
        .onChange(of: model.viewing) { _, viewing in
            PhotoWindowController.shared.window?.titleVisibility = viewing == nil ? .visible : .hidden
            PhotoWindowController.shared.setViewerOnly(viewing != nil && model.editing == nil)
        }
        .onChange(of: model.editing) { _, editing in
            PhotoWindowController.shared.setViewerOnly(model.viewing != nil && editing == nil)
        }
        .animation(.easeInOut(duration: 0.15), value: model.viewing)
        .animation(.easeInOut(duration: 0.15), value: model.editing)
        .tint(Color.effectiveAccent)
        .onAppear { applyPending(); if PhotoWindowView.debugSelectAll { Task { try? await Task.sleep(nanoseconds: 800_000_000); model.selectAll() } } }
        .onReceive(NotificationCenter.default.publisher(for: PhotoWindowController.requestNotification)) { _ in applyPending() }
        // Select all and delete from the keyboard, when the viewer is not open.
        .onKeyPress(characters: CharacterSet(charactersIn: "a"), phases: .down) { press in
            guard press.modifiers.contains(.command), model.viewing == nil else { return .ignored }
            model.selectAll(); return .handled
        }
        .onDeleteCommand { if model.viewing == nil, !model.selection.isEmpty { handleRemove() } }
        .onExitCommand { if model.viewing == nil { model.endSelecting() } }
        .confirmationDialog(String(localized: "Remove \(model.selection.count) photos from the library?"), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove from Library", role: .destructive) { model.removeTargets(model.targets(for: nil)); model.clearSelection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The files stay where they are.")
        }
        .confirmationDialog(String(localized: "Remove \(model.selection.count) photos from this album?"), isPresented: $confirmRemoveFromAlbum, titleVisibility: .visible) {
            Button("Remove from Album") { model.removeTargets(model.targets(for: nil)); model.clearSelection() }
            Button("Remove from Album and Library", role: .destructive) { model.removeTargetsFromLibrary(model.targets(for: nil)); model.clearSelection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The files stay where they are.")
        }
    }

    /// The same skeleton as the Player library window: a sidebar that is always there, and beside it a header (title, count,
    /// search, Add), an action bar that is always on screen, the content, and a footer.
    private var libraryView: some View {
        HStack(spacing: 0) {
            PhotoSidebar(model: model)
                .frame(width: CGFloat(sidebarWidth))
                .sidebarBackground()
            SidebarDivider(width: $sidebarWidth)
                .ignoresSafeArea(.container, edges: .top)
            VStack(spacing: 0) {
                header
                Divider()
                actionBar
                Divider()
                ZStack(alignment: .bottom) {
                    content
                    VStack(spacing: 6) {
                        if let progress = library.importProgress { ImportBar(progress: progress) }
                        if let summary = library.lastSummary { ImportReportBar(report: summary.report) { library.lastSummary = nil }.frame(maxWidth: 560) }
                        if let toast = model.toast { ToastBar(text: toast) }
                    }
                    .padding(10)
                }
                Divider()
                footer
            }
        }
        .frame(minWidth: PhotoWindowController.librarySize.width, minHeight: PhotoWindowController.librarySize.height)
    }

    private func applyPending() {
        guard let request = PhotoWindowController.shared.consumePending() else { return }
        model.scope = request.scope
        if let id = request.photo { model.open(id) }
    }

    /// In an album it asks whether the photos leave the library too; from All Photos a few are removed at once, many ask first.
    private func handleRemove() {
        if case .album = model.scope { confirmRemoveFromAlbum = true }
        else if model.selection.count > 1 { confirmRemove = true }
        else { model.removeTargets(model.targets(for: nil)); model.clearSelection() }
    }

    // MARK: Toolbar

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text(String(localized: "\(model.ids.count) photos")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            ToolbarSearchField(text: $model.search, width: 210)
            ToolbarPillButton(title: "Add", symbol: "plus", prominent: true) { PhotoActions.chooseFilesToAdd() }
                .help(Text("Add photos or folders"))
                .fixedSize()
        }
        .frame(height: ToolbarMetrics.height + 8)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    /// Always on screen, so what can be done with a selection is never a secret. The view controls (size, order, slideshow) sit
    /// at its right end.
    private var actionBar: some View {
        HStack(alignment: .center, spacing: 8) {
            if model.isSelecting {
                ToolbarPillButton(title: "Done", prominent: true) { model.endSelecting() }.fixedSize()
                ToolbarPillButton(title: model.selection.count == model.ids.count && !model.ids.isEmpty ? "Deselect All" : "Select All") {
                    if model.selection.count == model.ids.count { model.clearSelection() } else { model.selectAll() }
                }
                .fixedSize()
                .disabled(model.ids.isEmpty)
                Text(model.selection.isEmpty ? String(localized: "Nothing selected") : String(localized: "\(model.selection.count) of \(model.ids.count) selected"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                selectionActions.disabled(model.selection.isEmpty)
            } else {
                ToolbarPillButton(title: "Select", symbol: "checkmark.circle") { model.isSelecting = true }
                    .fixedSize()
                    .disabled(model.ids.isEmpty)
                Spacer(minLength: 8)
            }
            Divider().frame(height: 16)
            HStack(spacing: 5) {
                Image(systemName: "square.grid.3x3").font(.system(size: 10)).foregroundStyle(.secondary)
                Slider(value: $model.thumbSize, in: 80...320).frame(width: 80).controlSize(.mini)
                Image(systemName: "square.grid.2x2").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(height: ToolbarMetrics.height)
            Menu {
                ForEach(PhotoSort.choices(inAlbum: model.isAlbum)) { sort in
                    Button { model.currentSort = sort } label: { if model.currentSort == sort { Label(Self.sortName(sort), systemImage: "checkmark") } else { Text(Self.sortName(sort)) } }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 13)).frame(width: ToolbarMetrics.height, height: ToolbarMetrics.height).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(Text("Sort"))
            ToolbarIconButton(symbol: "play.rectangle", help: "Slideshow") { model.startSlideshow() }
                .disabled(model.ids.isEmpty)
        }
        .frame(height: ToolbarMetrics.height + 4)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Color.secondary.opacity(0.06))
    }

    private var footer: some View {
        HStack {
            Text(String(localized: "\(library.photoCount) photos in the library"))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            if library.missingCount > 0 {
                Label(String(localized: "\(library.missingCount) files missing"), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.coveWarning)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
    }

    private var selectionActions: some View {
        HStack(spacing: 8) {
            Menu {
                Button { model.newAlbum(named: "", with: model.targets(for: nil)) } label: { Label("New album…", systemImage: "plus") }
                if !library.albums.isEmpty { Divider() }
                ForEach(library.albums) { album in
                    if case .album(let current) = model.scope, current == album.id { EmptyView() } else {
                        Button(album.name) { model.addToAlbum(album.id, photos: model.targets(for: nil)) }
                    }
                }
            } label: { ToolbarPillLabel(title: "Add to album", symbol: "rectangle.stack.badge.plus", showsChevron: true) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            if model.canArrange {
                Menu {
                    Button { model.moveInAlbum(model.selection, .start) } label: { Label("Move to the start", systemImage: "arrow.up.to.line") }
                    Button { model.moveInAlbum(model.selection, .earlier) } label: { Label("Move earlier", systemImage: "arrow.up") }
                    Button { model.moveInAlbum(model.selection, .later) } label: { Label("Move later", systemImage: "arrow.down") }
                    Button { model.moveInAlbum(model.selection, .end) } label: { Label("Move to the end", systemImage: "arrow.down.to.line") }
                } label: { ToolbarPillLabel(title: "Arrange", symbol: "arrow.up.arrow.down", showsChevron: true) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            if case .album = model.scope {
                ToolbarPillButton(title: "Remove from album", symbol: "minus.circle") { handleRemove() }.fixedSize()
            } else {
                ToolbarPillButton(title: "Remove from Library", symbol: "trash") { handleRemove() }.fixedSize()
            }
        }
    }

    static func sortName(_ sort: PhotoSort) -> LocalizedStringKey {
        switch sort {
        case .manual: return "Custom order"
        case .takenNewest: return "Date taken, newest first"
        case .takenOldest: return "Date taken, oldest first"
        case .name: return "Name"
        case .addedNewest: return "Recently added"
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if library.photoCount == 0 && library.importProgress == nil {
            EmptyLibraryView()
        } else if model.ids.isEmpty && !model.isLoading {
            VStack(spacing: 8) {
                Image(systemName: model.search.isEmpty ? "rectangle.stack" : "magnifyingglass").font(.system(size: 34)).foregroundStyle(.secondary)
                Text(emptyText).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PhotoGridView(model: model)
        }
    }

    private var emptyText: LocalizedStringKey {
        if !model.search.isEmpty { return "No photos match your search." }
        if case .album = model.scope { return "This album is empty.\nDrag photos here from All Photos, or choose Add to album." }
        return "No photos."
    }
}

private struct EmptyLibraryView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("Your photo library is empty").font(.title3.weight(.semibold))
            Text("Add photos or folders with the button. Your files stay where they are: Cove only remembers where they are.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            Button { PhotoActions.chooseFilesToAdd() } label: { Label("Add Photos…", systemImage: "plus") }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Text("JPEG · PNG · HEIC · TIFF · GIF · WebP · BMP").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ImportBar: View {
    let progress: (done: Int, total: Int)
    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))).progressViewStyle(.linear)
            Text("Adding \(progress.done) / \(progress.total)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .frame(maxWidth: 420)
    }
}

private struct ToastBar: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .transition(.opacity)
    }
}


/// The strip under the open panel's file list: where the photos go as they are added.
@MainActor
final class AddToAlbumChooser: NSObject {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 34))
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let nameField = NSTextField()
    private let albums: [Album]
    private let newTag = -1
    private static let rememberedKey = "photos.lastAddAlbum"

    /// The album the last add went into, so the next one starts there. An add with no album forgets it; a new album is remembered once made.
    static func remember(_ destination: PhotoLibrary.Destination) {
        switch destination {
        case .none:
            UserDefaults.standard.removeObject(forKey: rememberedKey)
        case .existing(let id):
            UserDefaults.standard.set(Int(id), forKey: rememberedKey)
        case .new(let name):
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            if let album = PhotoLibrary.shared.albums.first(where: { $0.name == trimmed }) {
                UserDefaults.standard.set(Int(album.id), forKey: rememberedKey)
            }
        }
    }

    init(albums: [Album]) {
        self.albums = albums
        super.init()
        let label = NSTextField(labelWithString: String(localized: "Also put in album:"))
        label.font = .systemFont(ofSize: 12)
        popup.addItem(withTitle: String(localized: "None (library only)"))
        popup.menu?.addItem(.separator())
        for (index, album) in albums.enumerated() {
            let item = NSMenuItem(title: album.name, action: nil, keyEquivalent: "")
            item.tag = index + 1
            popup.menu?.addItem(item)
        }
        if !albums.isEmpty { popup.menu?.addItem(.separator()) }
        let new = NSMenuItem(title: String(localized: "New album…"), action: nil, keyEquivalent: ""); new.tag = newTag
        popup.menu?.addItem(new)
        if let saved = UserDefaults.standard.object(forKey: Self.rememberedKey) as? Int,
           let index = albums.firstIndex(where: { Int($0.id) == saved }) {
            popup.selectItem(withTag: index + 1)
        }
        popup.target = self
        popup.action = #selector(changed)
        nameField.placeholderString = String(localized: "Album name")
        nameField.isHidden = true
        for sub in [label, popup, nameField] { sub.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(sub) }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            popup.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            popup.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            popup.widthAnchor.constraint(equalToConstant: 190),
            nameField.leadingAnchor.constraint(equalTo: popup.trailingAnchor, constant: 8),
            nameField.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            nameField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
        ])
    }

    @objc private func changed() {
        nameField.isHidden = popup.selectedItem?.tag != newTag
        if !nameField.isHidden { nameField.window?.makeFirstResponder(nameField) }
    }

    var destination: PhotoLibrary.Destination {
        guard let tag = popup.selectedItem?.tag else { return .none }
        if tag == newTag { return .new(nameField.stringValue) }
        if tag >= 1, tag <= albums.count { return .existing(albums[tag - 1].id) }
        return .none
    }
}


/// Loads the photo being edited and hands it to the editor; when a copy is saved, opens the copy.
private struct PhotoEditorHost: View {
    @ObservedObject var model: PhotoBrowserModel
    let photoID: Int64
    @State private var photo: Photo?

    var body: some View {
        Group {
            if let photo {
                PhotoEditorView(photo: photo,
                                onClose: { model.closeEditor() },
                                onSaved: { newID, name in
                                    model.closeEditor()
                                    model.open(newID)
                                    model.show(toast: String(localized: "Saved “\(name)”"))
                                })
                    .id(photo.id)
            } else {
                Color(white: 0.04)
            }
        }
        .task(id: photoID) { photo = await PhotoLibrary.shared.photo(photoID) }
    }
}
