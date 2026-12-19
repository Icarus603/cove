//
//  PhotoNotchView.swift
//  boringNotch
//
//  The Photos tab in the notch: a quick look. Recent photos (or an album's) in a strip you scroll sideways; a click opens
//  that photo in the photo window, where the real work happens. Photos dropped on the tab are added to the library.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class PhotoNotchModel: ObservableObject {
    static let shared = PhotoNotchModel()

    @Published var scope: PhotoScope = PhotoScope.saved { didSet { PhotoScope.saved = scope; reload() } }
    @Published private(set) var ids: [Int64] = []
    /// `ids` laid out in two rows, each photo as wide as its own shape. Made here, not in the view, which is built afresh each time the
    /// notch opens: the strip is there at once.
    @Published private(set) var rows: [[StripItem]] = [[], []]
    struct StripItem: Identifiable { let id: Int64; let width: CGFloat }
    static let rowHeight: CGFloat = 104
    static let spacing: CGFloat = 4
    static let widthRange: ClosedRange<CGFloat> = 24...3000

    /// Puts each photo, in order, at the end of the shorter row, so the two rows come out about as long.
    static func layout(_ photos: [Photo]) -> [[StripItem]] {
        var result: [[StripItem]] = [[], []]
        var lengths: [CGFloat] = [0, 0]
        for photo in photos {
            let width = min(max((rowHeight * photo.aspectRatio).rounded(), widthRange.lowerBound), widthRange.upperBound)
            let row = lengths[0] <= lengths[1] ? 0 : 1
            result[row].append(StripItem(id: photo.id, width: width))
            lengths[row] += width + spacing
        }
        return result
    }
    /// How far the strip is scrolled, for each album (and All Photos): exactly where the user stopped, mid-photo included. The tab's view
    /// is built afresh each time the notch opens, so the place is kept here.
    var offsets: [PhotoScope: CGFloat] = [:]
    /// How far the row of album chips is scrolled.
    var chipOffset: CGFloat?
    /// The album `ids` belongs to. Switching albums shows the old list for a moment; its scrolling must not be taken for the new
    /// album's place.
    private(set) var idsScope: PhotoScope?
    private var observer: AnyCancellable?
    private var task: Task<Void, Never>?

    private init() {
        observer = PhotoLibrary.shared.$revision.dropFirst().sink { [weak self] _ in self?.reload() }
        reload()
    }

    /// The most recent photos only: a strip, not the whole library (that is what the window is for).
    func reload() {
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            // An album shows its photos in the order the user arranged; all photos, the newest first.
            let requested = scope
            let isAlbum: Bool = { if case .album = requested { return true } else { return false } }()
            let all = await PhotoLibrary.shared.ids(scope: requested, sort: isAlbum ? .manual : .takenNewest)
            guard !Task.isCancelled else { return }
            let shown = Array(all.prefix(300))
            let photos = await PhotoLibrary.shared.photos(shown)
            guard !Task.isCancelled else { return }
            idsScope = requested
            rows = Self.layout(photos)
            ids = shown
            if case .album(let id) = scope, PhotoLibrary.shared.summaryLoaded, !PhotoLibrary.shared.albums.contains(where: { $0.id == id }) { scope = .all }
        }
    }
}

struct PhotoNotchView: View {
    @ObservedObject private var library = PhotoLibrary.shared
    @ObservedObject private var model = PhotoNotchModel.shared
    @State private var naming = false
    @State private var nameText = ""

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                header
                if library.photoCount == 0 && library.importProgress == nil { empty } else { strip }
                if let progress = library.importProgress {
                    HStack(spacing: 6) {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))).progressViewStyle(.linear).tint(.effectiveAccent)
                        Text("Adding \(progress.done) / \(progress.total)").font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                    }
                } else if let summary = library.lastSummary {
                    ImportReportBar(report: summary.report, compact: true) { library.lastSummary = nil }
                }
            }
            .padding(.horizontal, 6)
        }
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        if naming { namingRow } else { chipRow }
    }

    private var namingRow: some View {
        HStack(spacing: 6) {
            NotchTextField(text: $nameText, placeholder: "Album name", symbol: "rectangle.stack", onCommit: { commitNewAlbum() })
            Button("Save") { commitNewAlbum() }.controlSize(.small).disabled(nameText.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel") { naming = false }.controlSize(.small)
        }
        .frame(height: 26)
    }

    private func commitNewAlbum() {
        let name = nameText
        naming = false
        Task { if let album = await PhotoLibrary.shared.createAlbum(named: name) { model.scope = .album(album.id) } }
    }

    private var chipRow: some View {
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        chip(String(localized: "All Photos"), selected: model.scope == .all) { model.scope = .all }.id(Int64(-1))
                        ForEach(library.albums) { album in
                            chip(album.name, selected: model.scope == .album(album.id)) { model.scope = .album(album.id) }.id(album.id)
                        }
                    }
                    // Inside the scroll view, so it can find it. Where the user left the row of albums stays; only they, or choosing an
                    // album, move it.
                    .background(ScrollOffsetMemory(
                        restore: model.chipOffset,
                        trigger: AnyHashable([model.scope.hashValue, library.albums.count]),
                        onChange: { model.chipOffset = $0 }
                    ))
                }
                // Open with the remembered album in view rather than with the row back at its start.
                .onAppear { scrollToSelected(proxy, animated: false) }
                .onChange(of: library.albums.count) { _, _ in scrollToSelected(proxy, animated: false) }
                .onChange(of: model.scope) { _, _ in scrollToSelected(proxy, animated: true) }
            }
            // A plus with the word beside it, as in the Player tab, so what it makes is plain without waiting for a tooltip.
            Button { nameText = ""; naming = true } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                    Text("Albums")
                }
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 24)
                .overlay(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1))
                .foregroundStyle(Color.white.opacity(0.85))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain).help(Text("New album…"))
            Button { PhotoActions.chooseFilesToAdd() } label: {
                Label("Add", systemImage: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(Color.white.opacity(0.92)))
                    .foregroundStyle(Color.black)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).help(Text("Add photos or folders"))
            Button { PhotoWindowController.shared.show(scope: model.scope) } label: {
                Label("Open Photos", systemImage: "arrow.up.forward.app")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(Color.white.opacity(0.92)))
                    .foregroundStyle(Color.black)
            }
            .buttonStyle(.plain)
        }
        .frame(height: 26)
    }

    private func scrollToSelected(_ proxy: ScrollViewProxy, animated: Bool) {
        guard case .album(let id) = model.scope else { return }
        if animated { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } } else { proxy.scrollTo(id, anchor: .center) }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(selected ? Color.white.opacity(0.92) : Color.white.opacity(0.1)))
            .foregroundStyle(selected ? Color.black : Color.white.opacity(0.85))
        }
        .buttonStyle(.plain)
    }

    // MARK: Body

    private var strip: some View {
        Group {
            if model.ids.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "rectangle.stack").font(.system(size: 20)).foregroundStyle(.secondary)
                    Text("This album is empty.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: PhotoNotchModel.spacing) {
                        ForEach(0..<2, id: \.self) { row in
                            LazyHStack(spacing: PhotoNotchModel.spacing) {
                                ForEach(model.rows[row]) { item in
                                    PhotoCell(id: item.id, size: PhotoNotchModel.rowHeight, width: item.width)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .onTapGesture { PhotoWindowController.shared.show(scope: model.scope, photo: item.id) }
                                }
                            }
                        }
                    }
                    // Inside the scroll view, so it can find it: keeps the offset as the user scrolls and goes back to it when built.
                    .background(ScrollOffsetMemory(
                        restore: model.offsets[model.scope],
                        onChange: { offset in
                            // The old list is shown for a moment after switching albums; its scrolling is not the new album's place.
                            if model.idsScope == model.scope { model.offsets[model.scope] = offset }
                        }
                    ))
                }
                // Built again when the list changes to another album's, so it opens at that album's place.
                .id("\(model.scope)-\(model.ids.first ?? 0)")
                .frame(height: 212)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28)).foregroundStyle(.secondary)
            Text("Your photo library is empty").font(.system(size: 12, weight: .semibold))
            Text("Use Add to put photos or folders in the library. Your files stay where they are.").font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("JPEG · PNG · HEIC · TIFF · GIF · WebP · BMP").font(.system(size: 9, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }
}

/// Remembers how far the scroll view around it is scrolled, to the point, and puts it back there when it is built again. SwiftUI has no
/// way to read or set a scroll view's offset before macOS 15 (only to scroll to a view, which lands on the view's edge), so this reaches
/// the NSScrollView behind it.
private struct ScrollOffsetMemory: NSViewRepresentable {
    let restore: CGFloat?
    /// Changes when the view itself moves the scroll view on purpose (scrolling an album's chip into view): that is followed, not undone.
    var trigger: AnyHashable = 0
    let onChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> Tracker {
        let tracker = Tracker()
        tracker.restore = restore
        tracker.trigger = trigger
        tracker.onChange = onChange
        return tracker
    }

    func updateNSView(_ tracker: Tracker, context: Context) {
        tracker.onChange = onChange
        if tracker.trigger != trigger { tracker.trigger = trigger; tracker.followUntil = Date().addingTimeInterval(0.6) }
    }

    final class Tracker: NSView {
        var restore: CGFloat?
        var trigger: AnyHashable = 0
        var followUntil = Date.distantPast
        var onChange: ((CGFloat) -> Void)?
        private var observer: NSObjectProtocol?
        /// Changes before the saved place is back in are SwiftUI laying the strip out at its start, not the user scrolling.
        private var armed = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // The strip has no size yet; wait for its first layout.
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        private func attach() {
            guard observer == nil, let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            place = restore ?? 0
            apply(restore, in: scroll)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.lastWheel = Date()
                return event
            }
            // The strip's width settles over the next frames as its photos are laid out: put it back again if it has drifted.
            for delay in [0.05, 0.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak scroll] in
                    guard let self, let scroll, let restore = self.restore, !self.userScrolled else { return }
                    if abs(scroll.contentView.bounds.origin.x - restore) > 0.5 { self.apply(restore, in: scroll) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak scroll] in
                guard let self else { return }
                // Wherever it came to rest by now is its place, if there was no saved one to go back to.
                if self.restore == nil, let scroll { self.place = scroll.contentView.bounds.origin.x }
                self.armed = true
            }
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                guard let self, self.armed, !self.correcting else { return }
                // Only a scroll the user made counts. SwiftUI also moves the offset a few points while it lays the strip out as the
                // notch opens, closes or resizes; that is put back, or the strip creeps sideways without anyone touching it.
                if Date().timeIntervalSince(self.lastWheel) < 0.2 || Date() < self.followUntil {
                    self.userScrolled = true
                    self.place = clip.bounds.origin.x
                    self.onChange?(self.place)
                } else if abs(clip.bounds.origin.x - self.place) > 0.01, let scroll = clip.enclosingScrollView {
                    self.correcting = true
                    self.apply(self.place, in: scroll)
                    self.correcting = false
                }
            }
        }

        private var userScrolled = false
        /// Where the user left the strip, and when the wheel last moved it.
        private var place: CGFloat = 0
        private var lastWheel = Date.distantPast
        private var correcting = false
        private var monitor: Any?

        private func apply(_ offset: CGFloat?, in scroll: NSScrollView) {
            guard let offset else { return }
            let clip = scroll.contentView
            let target = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: offset, y: clip.bounds.origin.y), size: clip.bounds.size)).origin
            clip.scroll(to: target)
            scroll.reflectScrolledClipView(clip)
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
