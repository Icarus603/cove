//
//  NotesStore.swift
//  boringNotch
//
//  The notes, kept as plain Markdown files: one file per note in Cove's Notes folder, so they can be read, searched and backed up
//  without Cove. A folder is a real sub-folder, the trash is the hidden `.trash` folder, and what Markdown has no place for (the
//  note's id, when it was made, pinned) sits in a small front-matter block at the top of the file. A note's first line is its title.
//  The newest edit is listed first. Writes are batched a moment after typing stops, and flushed when Cove quits.
//

import AppKit
import Combine
import Foundation

struct NoteFolder: Identifiable, Equatable, Hashable {
    /// The folder's name is its identity: it is the name of the folder on disk.
    var name: String
    var id: String { name }
}

struct Note: Identifiable, Equatable {
    var id = UUID()
    var text = ""
    var created = Date()
    var modified = Date()
    /// Pinned notes are listed first.
    var pinned = false
    /// The folder it is in (nil: the top level of the Notes folder).
    var folder: String?
    /// Set when the note was moved to the trash; it is gone for good 30 days later.
    var deletedAt: Date?

    private var lines: [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// The first line, with any Markdown heading marks taken off, or empty for a note with nothing written.
    var title: String {
        guard var first = lines.first else { return "" }
        while first.hasPrefix("#") { first.removeFirst() }
        return first.trimmingCharacters(in: .whitespaces)
    }
    /// The next line, for the list.
    var preview: String { lines.dropFirst().first ?? "" }
    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// What the list shows.
enum NoteScope: Hashable {
    case all
    case folder(String)
    case trash
}

@MainActor
final class NotesStore: ObservableObject {
    #if DEBUG
    /// scripts/shots.sh and the checks set this so a run uses a throw-away folder instead of the user's notes.
    static let shared = NotesStore(directory: ProcessInfo.processInfo.environment["COVE_NOTES_SANDBOX"].map { URL(fileURLWithPath: $0) })
    #else
    static let shared = NotesStore()
    #endif

    private static let selectedKey = "notes.selected"
    /// How long a note stays in the trash.
    static let trashDays = 30
    private static let trashName = ".trash"
    /// A folder name Cove keeps for itself (it is never listed as a folder of notes).
    static let attachmentsName = "attachments"

    /// The notes that are not in the trash, newest edit first.
    @Published private(set) var notes: [Note] = []
    /// The trash, most recently deleted first.
    @Published private(set) var trashed: [Note] = []
    @Published private(set) var folders: [NoteFolder] = []
    @Published var selectedID: UUID? {
        didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: Self.selectedKey) }
    }
    var pendingQuickNoteID: UUID?

    /// The Notes folder.
    let rootURL: URL
    private var fileURLs: [UUID: URL] = [:]
    private var dirty: Set<UUID> = []
    private var pendingSave: DispatchWorkItem?
    private var terminationObserver: NSObjectProtocol?
    private let fm = FileManager.default

    var attachmentsURL: URL { rootURL.appendingPathComponent(Self.attachmentsName) }
    private var trashURL: URL { rootURL.appendingPathComponent(Self.trashName) }

    init(directory: URL? = nil) {
        rootURL = directory ?? {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Cove"
            return support.appendingPathComponent(name).appendingPathComponent("Notes")
        }()
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        migrateLegacyFile()
        reload()
        if let saved = UserDefaults.standard.string(forKey: Self.selectedKey).flatMap(UUID.init(uuidString:)), notes.contains(where: { $0.id == saved }) {
            selectedID = saved
        } else {
            selectedID = notes.first?.id
        }
        terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    deinit { if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) } }

    // MARK: The files

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// The file's text: a front-matter block, a blank line, then the note.
    static func fileText(for note: Note) -> String {
        var head = ["---", "id: \(note.id.uuidString)", "created: \(isoFormatter.string(from: note.created))"]
        if note.pinned { head.append("pinned: true") }
        if let deleted = note.deletedAt {
            head.append("deleted: \(isoFormatter.string(from: deleted))")
            if let folder = note.folder { head.append("folder: \(folder)") }
        }
        head.append("---")
        return head.joined(separator: "\n") + "\n\n" + note.text
    }

    /// A note from a file's text. A file that has no front matter (one made outside Cove) is a note all the same.
    static func note(fromFileText raw: String, modified: Date, created: Date) -> Note {
        var note = Note(text: raw, created: created, modified: modified)
        let lines = raw.components(separatedBy: "\n")
        guard lines.first == "---", let close = lines.dropFirst().firstIndex(of: "---") else { return note }
        var body = Array(lines[(close + 1)...])
        if body.first == "" { body.removeFirst() }
        note.text = body.joined(separator: "\n")
        for line in lines[1..<close] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "id": if let id = UUID(uuidString: value) { note.id = id }
            case "created": if let date = isoFormatter.date(from: value) { note.created = date }
            case "pinned": note.pinned = value == "true"
            case "deleted": note.deletedAt = isoFormatter.date(from: value)
            case "folder": note.folder = value.isEmpty ? nil : value
            default: break
            }
        }
        return note
    }

    private func isReserved(_ name: String) -> Bool { name.hasPrefix(".") || name == Self.attachmentsName }

    /// Reads every note from disk. Notes that cannot be read as text are left alone and are not listed.
    private func reload() {
        var live: [Note] = [], gone: [Note] = []
        var urls: [UUID: URL] = [:]
        var names: [String] = []
        func read(_ url: URL, folder: String?, trash: Bool) {
            guard let data = try? Data(contentsOf: url), let raw = String(data: data, encoding: .utf8) else { return }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let modified = values?.contentModificationDate ?? Date()
            var note = Self.note(fromFileText: raw, modified: modified, created: values?.creationDate ?? modified)
            if urls[note.id] != nil { note.id = UUID() }   // two files claiming one id: the second is a copy
            if trash {
                note.deletedAt = note.deletedAt ?? modified
            } else {
                note.folder = folder
            }
            urls[note.id] = url
            if trash { gone.append(note) } else { live.append(note) }
        }
        func markdownFiles(in directory: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension.lowercased() == "md" }
        }
        for url in markdownFiles(in: rootURL) { read(url, folder: nil, trash: false) }
        let entries = (try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in entries where (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let name = entry.lastPathComponent
            guard !isReserved(name) else { continue }
            names.append(name)
            for url in markdownFiles(in: entry) { read(url, folder: name, trash: false) }
        }
        for url in markdownFiles(in: trashURL) { read(url, folder: nil, trash: true) }
        notes = live.sorted { $0.modified > $1.modified }
        trashed = gone.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        folders = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { NoteFolder(name: $0) }
        fileURLs = urls
        purgeExpired()
    }

    /// Notes from before notes were files lived in one `notes.json`. They are written out as files and the old file is kept beside
    /// them, renamed, so nothing is lost if anything about the move goes wrong.
    private func migrateLegacyFile() {
        let legacy = rootURL.appendingPathComponent("notes.json")
        guard let data = try? Data(contentsOf: legacy) else { return }
        struct Legacy: Decodable { var id: UUID; var text: String; var created: Date; var modified: Date }
        guard let old = try? JSONDecoder().decode([Legacy].self, from: data) else {
            // Not readable: keep the file where the user can find it rather than overwrite it.
            let aside = rootURL.appendingPathComponent("notes.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? fm.moveItem(at: legacy, to: aside)
            return
        }
        for item in old where !Note(text: item.text).isEmpty {
            let note = Note(id: item.id, text: item.text, created: item.created, modified: item.modified)
            let url = uniqueURL(in: rootURL, base: NotesExport.baseName(for: note), excluding: nil)
            guard (try? Self.fileText(for: note).write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
            try? fm.setAttributes([.modificationDate: item.modified, .creationDate: item.created], ofItemAtPath: url.path)
        }
        try? fm.moveItem(at: legacy, to: rootURL.appendingPathComponent("notes.json.migrated"))
    }

    /// "Title.md" in the folder, or "Title 2.md" and so on when that is taken by another file.
    private func uniqueURL(in directory: URL, base: String, excluding current: URL?) -> URL {
        var candidate = directory.appendingPathComponent(base + ".md")
        var n = 2
        while fm.fileExists(atPath: candidate.path), candidate != current {
            candidate = directory.appendingPathComponent("\(base) \(n).md")
            n += 1
        }
        return candidate
    }

    private func directory(for note: Note) -> URL {
        if note.deletedAt != nil { return trashURL }
        if let folder = note.folder { return rootURL.appendingPathComponent(folder) }
        return rootURL
    }

    /// A file name is kept while its title still matches it, so typing does not rename the file on every pause.
    private func fileName(_ url: URL, stillFits note: Note) -> Bool {
        let base = NotesExport.baseName(for: note)
        let name = url.deletingPathExtension().lastPathComponent
        if name == base { return true }
        guard name.hasPrefix(base + " ") else { return false }
        return Int(name.dropFirst(base.count + 1)) != nil
    }

    /// Writes one note to its file, moving it when its folder, its trash state or its title asks for another place.
    private func write(_ note: Note) {
        let dir = directory(for: note)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let old = fileURLs[note.id]
        let target: URL
        if let old, old.deletingLastPathComponent() == dir, fileName(old, stillFits: note) {
            target = old
        } else {
            target = uniqueURL(in: dir, base: NotesExport.baseName(for: note), excluding: old)
        }
        guard (try? Self.fileText(for: note).write(to: target, atomically: true, encoding: .utf8)) != nil else { return }
        // The file's date is the note's own edit time, so the order survives reading the folder again (and pinning or moving a
        // note, which are not edits, leaves its place in time alone).
        try? fm.setAttributes([.modificationDate: note.modified], ofItemAtPath: target.path)
        if let old, old != target { try? fm.removeItem(at: old) }
        fileURLs[note.id] = target
    }

    private func removeFile(for id: UUID) {
        if let url = fileURLs[id] { try? fm.removeItem(at: url) }
        fileURLs[id] = nil
        dirty.remove(id)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Writes what has changed now (and drops any write that was waiting).
    func flush() {
        pendingSave?.cancel(); pendingSave = nil
        let pending = dirty
        dirty = []
        for note in notes + trashed where pending.contains(note.id) { write(note) }
    }

    /// Reads the folder again: for notes added, changed or removed outside Cove.
    func rescan() {
        flush()
        let keep = selectedID
        reload()
        selectedID = notes.contains { $0.id == keep } ? keep : notes.first?.id
    }

    // MARK: Editing

    var selected: Note? { notes.first { $0.id == selectedID } }

    @discardableResult
    func newNote(in folder: String? = nil) -> Note {
        // An empty note that is already there is reused: pressing New twice does not pile up blank notes.
        if let blank = notes.first(where: { $0.isEmpty && $0.folder == folder }) { selectedID = blank.id; return blank }
        var note = Note()
        note.folder = folder
        notes.insert(note, at: 0)
        selectedID = note.id
        dirty.insert(note.id)
        scheduleSave()
        return note
    }

    func update(_ id: UUID, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        var note = notes.remove(at: index)
        note.text = text
        note.modified = Date()
        notes.insert(note, at: 0)
        dirty.insert(id)
        scheduleSave()
    }

    /// Moves a note to the trash, where it can be brought back for 30 days.
    func delete(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var note = notes.remove(at: index)
        note.deletedAt = Date()
        note.pinned = false
        trashed.insert(note, at: 0)
        write(note)
        if selectedID == id { selectedID = notes.indices.contains(index) ? notes[index].id : notes.last?.id }
        flush()
    }

    /// A note left with nothing in it goes away by itself, without passing through the trash.
    func removeIfEmpty(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].isEmpty else { return }
        notes.remove(at: index)
        removeFile(for: id)
        if selectedID == id { selectedID = notes.indices.contains(index) ? notes[index].id : notes.last?.id }
    }

    /// Takes a note out of the trash, back to its folder (or the top level, if that folder is gone).
    func restore(_ id: UUID) {
        guard let index = trashed.firstIndex(where: { $0.id == id }) else { return }
        var note = trashed.remove(at: index)
        note.deletedAt = nil
        if let folder = note.folder, !folders.contains(NoteFolder(name: folder)) { note.folder = nil }
        notes.append(note)
        notes.sort { $0.modified > $1.modified }
        write(note)
        selectedID = note.id
    }

    func deleteForever(_ id: UUID) {
        trashed.removeAll { $0.id == id }
        removeFile(for: id)
    }

    func emptyTrash() {
        for note in trashed { removeFile(for: note.id) }
        trashed = []
    }

    /// Drops what has been in the trash for more than the 30 days.
    func purgeExpired(now: Date = Date()) {
        let limit = now.addingTimeInterval(-Double(Self.trashDays) * 86_400)
        for note in trashed where (note.deletedAt ?? now) < limit { removeFile(for: note.id) }
        trashed.removeAll { ($0.deletedAt ?? now) < limit }
    }

    /// Everything, the trash too.
    func deleteAll() {
        for note in notes + trashed { removeFile(for: note.id) }
        notes = []
        trashed = []
        selectedID = nil
    }

    func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].pinned != pinned else { return }
        notes[index].pinned = pinned   // not an edit of the text: the note keeps its place in time
        dirty.insert(id)
        scheduleSave()
    }

    // MARK: Folders

    private static func folderName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\\0").union(.controlCharacters)
        var clean = name.components(separatedBy: forbidden).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while clean.hasPrefix(".") { clean.removeFirst() }
        return clean
    }

    /// Makes a folder. A name that is already taken (or is the name of a place Cove keeps for itself) gets a number.
    @discardableResult
    func createFolder(named name: String) -> NoteFolder {
        var base = Self.folderName(name)
        if base.isEmpty { base = String(localized: "Untitled folder") }
        if base.lowercased() == Self.attachmentsName { base += " 2" }
        var candidate = base, n = 2
        while folders.contains(where: { $0.name.lowercased() == candidate.lowercased() }) { candidate = "\(base) \(n)"; n += 1 }
        try? fm.createDirectory(at: rootURL.appendingPathComponent(candidate), withIntermediateDirectories: true)
        let folder = NoteFolder(name: candidate)
        folders.append(folder)
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return folder
    }

    /// Renames the folder on disk. Returns the name it now has, or nil when the new name is empty or already taken.
    @discardableResult
    func renameFolder(_ folder: NoteFolder, to name: String) -> String? {
        let clean = Self.folderName(name)
        guard !clean.isEmpty, clean.lowercased() != Self.attachmentsName,
              !folders.contains(where: { $0.name.lowercased() == clean.lowercased() && $0.name != folder.name }),
              let index = folders.firstIndex(of: folder) else { return nil }
        flush()
        let from = rootURL.appendingPathComponent(folder.name), to = rootURL.appendingPathComponent(clean)
        if clean != folder.name {
            // A name that differs only in case is one folder on a case-insensitive disk: it goes through a temporary name.
            if clean.lowercased() == folder.name.lowercased() {
                let temp = rootURL.appendingPathComponent(".rename-\(UUID().uuidString)")
                guard (try? fm.moveItem(at: from, to: temp)) != nil, (try? fm.moveItem(at: temp, to: to)) != nil else { return nil }
            } else {
                guard (try? fm.moveItem(at: from, to: to)) != nil else { return nil }
            }
        }
        folders[index] = NoteFolder(name: clean)
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for i in notes.indices where notes[i].folder == folder.name { notes[i].folder = clean }
        for i in trashed.indices where trashed[i].folder == folder.name { trashed[i].folder = clean }
        for (id, url) in fileURLs where url.deletingLastPathComponent() == from { fileURLs[id] = to.appendingPathComponent(url.lastPathComponent) }
        return clean
    }

    /// The notes in it are kept, and are listed at the top level.
    func deleteFolder(_ folder: NoteFolder) {
        flush()
        let from = rootURL.appendingPathComponent(folder.name)
        for i in notes.indices where notes[i].folder == folder.name {
            notes[i].folder = nil
            write(notes[i])   // to the top level, before the folder goes
        }
        for i in trashed.indices where trashed[i].folder == folder.name { trashed[i].folder = nil }
        // Anything else in there (not a note Cove knows) is not deleted with it: the folder is only removed when it is empty.
        if ((try? fm.contentsOfDirectory(atPath: from.path)) ?? []).isEmpty { try? fm.removeItem(at: from) }
        folders.removeAll { $0 == folder }
    }

    func move(_ id: UUID, toFolder folder: String?) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].folder != folder else { return }
        notes[index].folder = folder
        write(notes[index])
    }

    // MARK: Listing

    /// Notes whose text contains the search (all of them when it is empty), pinned ones first.
    func notes(matching search: String, in scope: NoteScope = .all) -> [Note] {
        let query = search.trimmingCharacters(in: .whitespaces)
        var found: [Note]
        switch scope {
        case .all: found = notes
        case .folder(let name): found = notes.filter { $0.folder == name }
        case .trash: found = trashed
        }
        if !query.isEmpty { found = found.filter { $0.text.localizedCaseInsensitiveContains(query) } }
        guard scope != .trash else { return found }
        // A stable partition: pinned first, each part in the order it already has.
        return found.filter(\.pinned) + found.filter { !$0.pinned }
    }

    func count(in scope: NoteScope) -> Int { notes(matching: "", in: scope).count }
}
