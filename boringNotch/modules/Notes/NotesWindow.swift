//
//  NotesWindow.swift
//  boringNotch
//
//  The Notes window: an editor and nothing else. Writing is not to be interrupted, so the window opens on the note alone, in a
//  column of text, with a bar of quiet icons above it. The list of notes (with its folders, search and the trash) is a panel that
//  comes over the left edge when asked for and goes again when a note is chosen. The title bar is the shared one (see
//  ImmersiveChrome), as in the Photos and the Settings windows: the window buttons in the same place, and the icons on their line.
//  The Notes tab in the notch stays the quick way in; both show the same notes.
//

import AppKit
import SwiftUI

@MainActor
final class NotesWindowController: NSObject, NSWindowDelegate {
    static let shared = NotesWindowController()

    private(set) var window: NSWindow?
    /// A note to show when the window comes up.
    private(set) var pending: UUID?

    func show(noteID: UUID? = nil) {
        pending = noteID
        NotesStore.shared.rescan()   // notes added or changed in the folder from outside; before the view, which starts on what is here
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            ImmersiveChrome.configure(window, toolbarIdentifier: "CoveNotesToolbar")
            window.title = String(localized: "Notes")
            window.titleVisibility = .hidden   // an editor needs no title, and the icons take that place on the line of the window buttons
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
            window.minSize = NSSize(width: 560, height: 420)
            window.identifier = NSUserInterfaceItemIdentifier("CoveNotesWindow")
            let hosting = NSHostingController(rootView: NotesWindowView().coveAccent())
            hosting.sizingOptions = []
            window.contentViewController = hosting
            window.delegate = self
            window.setContentSize(NSSize(width: 900, height: 680))   // the hosting view would otherwise bring it down to its minimum
            if !window.setFrameUsingName("CoveNotesWindow") { window.center() }
            window.setFrameAutosaveName("CoveNotesWindow")
            self.window = window
        }
        AppActivation.windowOpened("notes")
        AppDelegate.current?.closeNotchEverywhere()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .coveNotesWindowRequested, object: nil)
    }

    func consumePending() -> UUID? {
        defer { pending = nil }
        return pending
    }

    func windowWillEnterFullScreen(_ notification: Notification) { ImmersiveChrome.willEnterFullScreen(window) }
    func windowWillExitFullScreen(_ notification: Notification) { ImmersiveChrome.willExitFullScreen(window) }
    func windowDidExitFullScreen(_ notification: Notification) { ImmersiveChrome.didExitFullScreen(window) }

    func windowWillClose(_ notification: Notification) {
        NotesStore.shared.flush()
        AppActivation.windowClosed("notes")
        DispatchQueue.main.async { [weak self] in self?.window = nil }
    }
}

extension Notification.Name {
    static let coveNotesWindowRequested = Notification.Name("CoveNotesWindowRequested")
}

struct NotesWindowView: View {
    @ObservedObject private var store = NotesStore.shared
    @State private var scope: NoteScope = .all
    @State private var search = ""
    @State private var selection: UUID?
    @State private var showList: Bool
    @State private var folderField: FolderField?
    @State private var folderText = ""
    @State private var confirmDeleteFolder: NoteFolder?
    @State private var confirmEmptyTrash = false
    @State private var confirmDeleteForever: UUID?

    private enum FolderField: Equatable { case new, rename(NoteFolder) }

    /// The header's height: twice the distance of the window buttons' centre from the top edge (measured: 26 pt), so that the
    /// buttons have the same space above and below them and the icons, centred in it, are level with them.
    private static let barHeight: CGFloat = 52

    /// `showingList` opens the window with the list already out (for the screenshots; the window itself opens without it).
    init(showingList: Bool = false) {
        // The note to show is known before the first draw, so the editor is made with it and the window never shows an empty page
        // while it waits for a second pass to pick one.
        let store = NotesStore.shared
        let wanted = NotesWindowController.shared.pending
        _selection = State(initialValue: wanted.flatMap { id in store.notes.contains { $0.id == id } ? id : nil } ?? store.selectedID ?? store.notes.first?.id)
        #if DEBUG
        let forced = ProcessInfo.processInfo.environment["COVE_NOTES_SHOW_LIST"] != nil   // the window screenshots
        _showList = State(initialValue: showingList || forced)
        #else
        _showList = State(initialValue: showingList)
        #endif
    }

    private var shown: [Note] { store.notes(matching: search, in: scope) }
    private var current: Note? {
        (scope == .trash ? store.trashed : store.notes).first { $0.id == selection }
            ?? store.notes.first { $0.id == selection }
            ?? store.trashed.first { $0.id == selection }
    }

    var body: some View {
        // The header is the top layer: whatever is under it, nothing is ever drawn over it. Everything else starts below it.
        ZStack(alignment: .top) {
            // The list is laid over the text and the text keeps its size: opening or closing the list lays nothing out again,
            // so the note does not flicker or move.
            ZStack(alignment: .leading) {
                editorArea
                if showList {
                    Color.clear.contentShape(Rectangle()).onTapGesture { showList = false }
                    listPanel
                        .frame(width: 310)
                        .frame(maxHeight: .infinity)
                        // A shape as the background: a colour or material given to `.background` runs on up under the title bar.
                        .background(Rectangle().fill(Color(nsColor: .windowBackgroundColor)))
                        .overlay(alignment: .trailing) { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1) }
                        .shadow(color: .black.opacity(0.10), radius: 8, x: 2, y: 0)
                }
            }
            .padding(.top, Self.barHeight)
            header
        }
        .transaction { $0.animation = nil }   // it simply is there or not
        .ignoresSafeArea(.container, edges: .top)   // the text runs up to the top edge, under the see-through title bar
        .frame(minWidth: 560, minHeight: 420)
        .onAppear { applyPending() }
        .onReceive(NotificationCenter.default.publisher(for: .coveNotesWindowRequested)) { _ in applyPending() }
        .onChange(of: selection) { old, new in
            if old != new { leave(old) }
            if scope != .trash, let new { store.selectedID = new }
        }
        .onChange(of: store.folders) { _, folders in
            if case .folder(let name) = scope, !folders.contains(NoteFolder(name: name)) { scope = .all }
        }
        .confirmationDialog(
            confirmDeleteFolder.map { String(localized: "Delete the folder “\($0.name)”?") } ?? "",
            isPresented: Binding(get: { confirmDeleteFolder != nil }, set: { if !$0 { confirmDeleteFolder = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Folder", role: .destructive) {
                if let folder = confirmDeleteFolder { store.deleteFolder(folder) }
                confirmDeleteFolder = nil
            }
            Button("Cancel", role: .cancel) { confirmDeleteFolder = nil }
        } message: { Text("The notes in it are kept.") }
        .confirmationDialog("Empty the Trash?", isPresented: $confirmEmptyTrash, titleVisibility: .visible) {
            Button("Empty Trash", role: .destructive) { store.emptyTrash(); selection = nil }
            Button("Cancel", role: .cancel) {}
        } message: { Text("These notes will be deleted for good.") }
        .confirmationDialog("Delete this note for good?", isPresented: Binding(get: { confirmDeleteForever != nil }, set: { if !$0 { confirmDeleteForever = nil } }), titleVisibility: .visible) {
            Button("Delete Permanently", role: .destructive) {
                if let id = confirmDeleteForever { store.deleteForever(id); selection = store.notes.first?.id }
                confirmDeleteForever = nil
            }
            Button("Cancel", role: .cancel) { confirmDeleteForever = nil }
        } message: { Text("This cannot be undone.") }
    }

    private func applyPending() {
        if let id = NotesWindowController.shared.consumePending(), store.notes.contains(where: { $0.id == id }) {
            scope = .all; search = ""; selection = id
        } else if current == nil {
            selection = store.selectedID ?? store.notes.first?.id
        }
    }

    /// Leaving a note: one left with nothing in it goes away by itself.
    private func leave(_ id: UUID?) {
        guard let id else { return }
        store.removeIfEmpty(id)
        store.flush()
    }

    // MARK: The editor

    private var editorArea: some View {
        Group {
            if let note = current {
                MarkdownEditor(noteID: note.id, text: note.text, editable: note.deletedAt == nil) { text in
                    store.update(note.id, text: text)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "square.and.pencil").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text("Press ⌘N to write a note.").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: The header

    /// The strip along the top, on the line of the window buttons: the list button at the left, the note's title in the middle, the
    /// note's menu and New at the right. Nothing is ever drawn over it, and a line under it keeps it apart from the text.
    private var header: some View {
        ZStack {
            Text(headerTitle)
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                .padding(.horizontal, 220)   // clear of the buttons on both sides
            HStack(spacing: 4) {
                ToolbarIconButton(symbol: "sidebar.left", help: "Show Notes") { showList.toggle() }
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(showList ? Color.primary.opacity(0.12) : .clear))
                    .keyboardShortcut("l", modifiers: .command)
                Spacer(minLength: 8)
                if let note = current, note.deletedAt != nil {
                    Text("In the Trash until \(Self.deleteDate(note))").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    ToolbarPillButton(title: "Restore", symbol: "arrow.uturn.backward") { store.restore(note.id); scope = .all; selection = note.id }
                    ToolbarPillButton(title: "Delete Permanently", symbol: "trash") { confirmDeleteForever = note.id }
                } else {
                    if let note = current { noteMenu(note) }
                    ToolbarIconButton(symbol: "square.and.pencil", help: "New Note") { newNote() }
                        .keyboardShortcut("n", modifiers: .command)
                        .offset(y: -1)   // measured: the pencil's tip sticks up, which makes its square sit lower than the other icons
                }
            }
            .padding(.leading, ImmersiveChrome.leadingInsetForButtons).padding(.trailing, 16)
        }
        .frame(height: Self.barHeight)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1) }
    }

    private var headerTitle: String {
        guard let note = current else { return "" }
        return note.title.isEmpty ? String(localized: "New Note") : note.title
    }

    /// Everything else a note can have done to it, in one menu.
    private func noteMenu(_ note: Note) -> some View {
        Menu {
            Text("Edited \(note.modified.formatted(date: .abbreviated, time: .shortened))")
            Divider()
            Button { store.setPinned(note.id, !note.pinned) } label: { Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") }
            moveMenu(note)
            Button { NotesExport.export(note) } label: { Label("Export as Markdown…", systemImage: "square.and.arrow.up") }
            Divider()
            Button(role: .destructive) { store.delete(note.id); selection = store.notes.first?.id } label: { Label("Move to Trash", systemImage: "trash") }
        } label: {
            // The same 28 pt square as ToolbarIconButton, so the two icons at the right are level with each other and with the list button.
            Image(systemName: "ellipsis.circle").font(.system(size: 13, weight: .regular)).frame(width: ToolbarMetrics.height, height: ToolbarMetrics.height).contentShape(Rectangle())
                .offset(y: 0.5)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(Text("More"))
    }

    private func moveMenu(_ note: Note) -> some View {
        Menu {
            Button { store.move(note.id, toFolder: nil) } label: {
                if note.folder == nil { Label("No Folder", systemImage: "checkmark") } else { Text("No Folder") }
            }
            if !store.folders.isEmpty { Divider() }
            ForEach(store.folders) { folder in
                Button { store.move(note.id, toFolder: folder.name) } label: {
                    if note.folder == folder.name { Label(folder.name, systemImage: "checkmark") } else { Text(folder.name) }
                }
            }
        } label: { Label("Move to Folder", systemImage: "folder") }
    }

    private func newNote() {
        search = ""
        var folder: String?
        if case .folder(let name) = scope { folder = name }
        if scope == .trash { scope = .all }
        selection = store.newNote(in: folder).id
        showList = false
    }

    private static func deleteDate(_ note: Note) -> String {
        let date = (note.deletedAt ?? Date()).addingTimeInterval(Double(NotesStore.trashDays) * 86_400)
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    // MARK: The list

    private var scopeTitle: String {
        switch scope {
        case .all: return String(localized: "All Notes")
        case .folder(let name): return name
        case .trash: return String(localized: "Trash")
        }
    }

    private var listPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                scopeMenu
                Spacer(minLength: 4)
                if scope == .trash {
                    ToolbarPillButton(title: "Empty") { confirmEmptyTrash = true }.disabled(store.trashed.isEmpty)
                } else {
                    ToolbarPillButton(title: "New", symbol: "plus", prominent: true) { newNote() }
                }
            }
            .frame(height: ToolbarMetrics.height + 8)
            .padding(.horizontal, 14).padding(.top, 8)
            if let field = folderField {
                TextField("Folder name", text: $folderText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitFolder(field) }
                    .onExitCommand { folderField = nil }
                    .padding(.horizontal, 14).padding(.bottom, 6)
            }
            ToolbarSearchField(text: $search, width: 302).padding(.bottom, 8)
            Divider()
            if shown.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: scope == .trash ? "trash" : "note.text").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text(emptyText).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { note in
                            NoteListRow(note: note, selected: note.id == selection, inTrash: scope == .trash) {
                                selection = note.id
                                showList = false
                            }
                            .contextMenu { rowMenu(note) }
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                }
            }
        }
    }

    /// Which notes the list shows. Folders and the trash live here, in one menu, rather than in a column of their own.
    private var scopeMenu: some View {
        Menu {
            scopeItem("All Notes", .all, symbol: "note.text", count: store.count(in: .all))
            if !store.folders.isEmpty { Divider() }
            ForEach(store.folders) { folder in
                scopeItem(folder.name, .folder(folder.name), symbol: "folder", count: store.count(in: .folder(folder.name)))
            }
            Divider()
            scopeItem("Trash", .trash, symbol: "trash", count: store.trashed.count)
            Divider()
            Button { folderText = ""; folderField = .new } label: { Label("New Folder…", systemImage: "folder.badge.plus") }
            if case .folder(let name) = scope, let folder = store.folders.first(where: { $0.name == name }) {
                Button { folderText = folder.name; folderField = .rename(folder) } label: { Label("Rename Folder…", systemImage: "pencil") }
                Button(role: .destructive) { confirmDeleteFolder = folder } label: { Label("Delete Folder…", systemImage: "trash") }
            }
        } label: {
            HStack(spacing: 5) {
                Text(scopeTitle).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private func scopeItem(_ title: String, _ target: NoteScope, symbol: String, count: Int) -> some View {
        Button {
            scope = target
            let inScope = store.notes(matching: "", in: target)
            if !inScope.contains(where: { $0.id == selection }) { selection = inScope.first?.id }
        } label: {
            // A fixed entry's name is looked up here; a folder's name is shown as it is.
            let name = target == .all ? String(localized: "All Notes") : target == .trash ? String(localized: "Trash") : title
            Label("\(name)  \(count)", systemImage: scope == target ? "checkmark" : symbol)
        }
    }

    private func commitFolder(_ field: FolderField) {
        let name = folderText
        folderField = nil
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        switch field {
        case .new:
            scope = .folder(store.createFolder(named: name).name)
        case .rename(let folder):
            if let renamed = store.renameFolder(folder, to: name), scope == .folder(folder.name) { scope = .folder(renamed) }
        }
    }

    private var emptyText: String {
        if !search.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "No matching notes") }
        switch scope {
        case .trash: return String(localized: "The Trash is empty")
        default: return String(localized: "No notes here yet")
        }
    }

    @ViewBuilder
    private func rowMenu(_ note: Note) -> some View {
        if note.deletedAt != nil {
            Button { store.restore(note.id); scope = .all; selection = note.id } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
            Button(role: .destructive) { confirmDeleteForever = note.id } label: { Label("Delete Permanently…", systemImage: "trash") }
        } else {
            Button { store.setPinned(note.id, !note.pinned) } label: { Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") }
            moveMenu(note)
            Button { NotesExport.export(note) } label: { Label("Export as Markdown…", systemImage: "square.and.arrow.up") }
            Divider()
            Button(role: .destructive) { store.delete(note.id); if selection == note.id { selection = store.notes.first?.id } } label: { Label("Move to Trash", systemImage: "trash") }
        }
    }
}

private struct NoteListRow: View {
    let note: Note
    let selected: Bool
    let inTrash: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if note.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(selected ? Color.white.opacity(0.9) : Color.effectiveAccent) }
                    Text(note.title.isEmpty ? String(localized: "New Note") : note.title)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(selected ? Color.white : (note.title.isEmpty ? Color.secondary : Color.primary))
                }
                HStack(spacing: 6) {
                    Text(Self.dateText(inTrash ? (note.deletedAt ?? note.modified) : note.modified)).fixedSize()
                    Text(verbatim: note.preview).lineLimit(1)
                }
                .font(.system(size: 11)).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.effectiveAccent : (hovering ? Color.primary.opacity(0.07) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    /// The time for today's notes, the date for older ones.
    private static func dateText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .omitted)
    }
}
