//
//  RecordingEditor.swift
//  boringNotch
//
//  A finished recording in a window of its own, to cut its beginning and end and, when the microphone has a track to itself, to
//  balance it against the Mac's sound. Saving makes a new file beside the old one, on the shelf like any recording.
//

import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor
final class RecordingEditorModel: ObservableObject {
    let url: URL
    let player: AVPlayer
    @Published private(set) var duration = 0.0
    @Published private(set) var time = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var isFilm = false
    @Published private(set) var trackCount = 1
    /// Loudness along the recording, 0 to 1.
    @Published private(set) var shape: [Double] = []
    @Published private(set) var stills: [NSImage] = []
    @Published var from = 0.0
    @Published var to = 0.0
    @Published var volumes: [Float] = [1, 1] { didSet { applyVolumes() } }
    @Published private(set) var isSaving = false
    @Published private(set) var progress = 0.0
    @Published var error: String?

    private var observer: Any?
    private var tracks: [AVAssetTrack] = []
    var onSaved: () -> Void = {}

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.passed(time.seconds) }
        }
    }

    func load() async {
        let asset = AVURLAsset(url: url)
        duration = (try? await asset.load(.duration).seconds) ?? 0
        to = duration
        tracks = (try? await player.currentItem?.asset.loadTracks(withMediaType: .audio)) ?? []
        trackCount = tracks.count
        isFilm = ((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty == false
        if isFilm { await loadStills(asset) }
        else { shape = await Task.detached(priority: .userInitiated) { [url] in await Self.loudness(of: url, pieces: 240) }.value }
    }

    private func loadStills(_ asset: AVURLAsset) async {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 160)
        for index in 0..<10 {
            let at = CMTime(seconds: duration * (Double(index) + 0.5) / 10, preferredTimescale: 600)
            guard let image = try? await generator.image(at: at).image else { continue }
            stills.append(NSImage(cgImage: image, size: .zero))
        }
    }

    /// Reads the sound at a low rate, which is plenty for a drawing even of a meeting hours long.
    private nonisolated static func loudness(of url: URL, pieces: Int) async -> [Double] {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty, let length = try? await asset.load(.duration).seconds, length > 0,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        guard reader.startReading() else { return [] }
        var result = [Double](repeating: 0, count: pieces)
        while let sample = output.copyNextSampleBuffer() {
            let start = sample.presentationTimeStamp.seconds
            try? sample.withAudioBufferList { list, _ in
                guard let data = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
                for frame in 0..<sample.numSamples {
                    let index = min(max(Int((start + Double(frame) / 8000) / length * Double(pieces)), 0), pieces - 1)
                    result[index] += Double(data[frame] * data[frame])
                }
            }
        }
        let frames = max(length * 8000 / Double(pieces), 1)
        return result.map { RecorderMath.level(rms: ($0 / frames).squareRoot()) }
    }

    private func applyVolumes() {
        guard trackCount > 1 else { return }
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.enumerated().map { index, track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(index < volumes.count ? volumes[index] : 1, at: .zero)
            return parameters
        }
        player.currentItem?.audioMix = mix
    }

    // MARK: Playing

    private func passed(_ seconds: Double) {
        time = seconds
        isPlaying = player.timeControlStatus != .paused
        if isPlaying, seconds >= to { player.pause(); isPlaying = false }
    }

    func togglePlay() {
        if player.timeControlStatus != .paused { player.pause(); isPlaying = false; return }
        if time >= to - 0.05 || time < from { seek(from) }
        player.play()
        isPlaying = true
    }

    func seek(_ seconds: Double) {
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func close() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        player.replaceCurrentItem(with: nil)
    }

    // MARK: Saving

    private var isTrimmed: Bool { from > 0.01 || to < duration - 0.01 }
    private var isBalanced: Bool { trackCount > 1 && volumes != [1, 1] }
    var canSave: Bool { !isSaving && to > from && (isTrimmed || isBalanced) }

    func save() {
        guard canSave else { return }
        player.pause()
        isPlaying = false
        isSaving = true
        error = nil
        var edit = RecordingFinisher.Edit(volumes: trackCount > 1 ? volumes : [])
        if isTrimmed {
            edit.range = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
        }
        let folder = RecordingStore.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let made = folder.appendingPathComponent(String(localized: "\(url.deletingPathExtension().lastPathComponent) (edited)")).appendingPathExtension(url.pathExtension)
        Task {
            defer { try? FileManager.default.removeItem(at: folder); isSaving = false }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await RecordingFinisher.edited(url, edit: edit, bitRate: 256, to: made) { value in Task { @MainActor [weak self] in self?.progress = value } }
                guard RecordingStore.deliver(made) != nil else { throw RecordingFinisher.Failure.unsupported }
                onSaved()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

@MainActor
final class RecordingEditorController: NSObject, NSWindowDelegate {
    private static var open: [RecordingEditorController] = []
    private let model: RecordingEditorModel
    private let window: NSWindow
    private let name = "recording-\(UUID().uuidString)"

    static func open(_ url: URL) {
        AppDelegate.current?.closeNotchEverywhere()
        if let existing = open.first(where: { $0.model.url == url }) { return existing.bringForward() }
        Task {
            let film = ((try? await AVURLAsset(url: url).loadTracks(withMediaType: .video)) ?? []).isEmpty == false
            let controller = RecordingEditorController(url: url, isFilm: film)
            open.append(controller)
            controller.bringForward()
        }
    }

    private init(url: URL, isFilm: Bool) {
        model = RecordingEditorModel(url: url)
        let size = isFilm ? NSSize(width: 900, height: 660) : NSSize(width: 720, height: 300)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.titleVisibility = .hidden
        ImmersiveChrome.configure(window, toolbarIdentifier: "CoveRecordingToolbar")
        window.title = url.lastPathComponent
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.identifier = NSUserInterfaceItemIdentifier("CoveRecordingWindow")
        let hosting = NSHostingController(rootView: RecordingEditorView(model: model).coveAccent())
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        window.contentMinSize = isFilm ? NSSize(width: 640, height: 480) : NSSize(width: 600, height: 280)
        window.center()
        window.delegate = self
        model.onSaved = { [weak self] in self?.window.close() }
        Task { await model.load() }
    }

    private func bringForward() {
        AppActivation.windowOpened(name)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillEnterFullScreen(_ notification: Notification) { ImmersiveChrome.willEnterFullScreen(window) }
    func windowWillExitFullScreen(_ notification: Notification) { ImmersiveChrome.willExitFullScreen(window) }
    func windowDidExitFullScreen(_ notification: Notification) { ImmersiveChrome.didExitFullScreen(window) }

    func windowWillClose(_ notification: Notification) {
        model.close()
        AppActivation.windowClosed(name)
        DispatchQueue.main.async { [self] in
            window.contentViewController = nil
            Self.open.removeAll { $0 === self }
        }
    }
}

struct RecordingEditorView: View {
    @ObservedObject var model: RecordingEditorModel
    @ObservedObject private var chrome = ImmersiveChrome.Metrics.shared

    var body: some View {
        VStack(spacing: 14) {
            header
            if model.isFilm { VideoSurface(player: model.player).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { Spacer(minLength: 0) }
            VStack(spacing: 14) {
                TrimBar(model: model).frame(height: model.isFilm ? 56 : 84)
                controls
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(verbatim: model.url.deletingPathExtension().lastPathComponent).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let error = model.error { Text(verbatim: error).font(.system(size: 11)).foregroundStyle(SystemHue.alert.color).lineLimit(1) }
            if model.isSaving { ProgressView(value: model.progress).frame(width: 90) }
            ToolbarPillButton(title: "Save as New", prominent: true) { model.save() }
                .disabled(!model.canSave).opacity(model.canSave ? 1 : 0.4)
                .keyboardShortcut("s", modifiers: .command)
        }
        .frame(height: ToolbarMetrics.height)
        .padding(.leading, ImmersiveChrome.leadingInsetForButtons)
        .padding(.trailing, 16)
        .padding(.top, chrome.controlsTopInset)
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16)).frame(width: 32, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            Text(RecorderMath.clock(model.time)).font(.notchNumber(size: 12, weight: .medium))
            if model.trackCount > 1 {
                volume("speaker.wave.2.fill", "Mac's sound", 0, .cpu)
                volume("mic.fill", "Microphone", 1, .memory)
            }
            Spacer()
            Text(verbatim: "\(RecorderMath.clock(model.from)) – \(RecorderMath.clock(model.to)) · \(RecorderMath.clock(model.to - model.from))")
                .font(.notchNumber(size: 12)).foregroundStyle(.secondary)
        }
        .frame(height: 28)
    }

    /// Up to twice as loud; the middle is as it was recorded.
    private func volume(_ symbol: String, _ help: LocalizedStringKey, _ index: Int, _ hue: SystemHue) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(hue.color)
            ThinSlider(value: Double(model.volumes[index]) / 2, tint: hue.color) { model.volumes[index] = Float($0 * 2) }
                .frame(width: 92, height: 14)
        }
        .help(Text(help))
    }
}

/// The recording from end to end: stills of a film, the loudness of a sound. The two handles cut it, a click moves the playhead.
private struct TrimBar: View {
    @ObservedObject var model: RecordingEditorModel
    private static let handle: CGFloat = 12
    private static let shortest = 0.5

    var body: some View {
        GeometryReader { geo in
            let inner = geo.size.width - Self.handle * 2
            let x = { (seconds: Double) in Self.handle + inner * CGFloat(model.duration > 0 ? seconds / model.duration : 0) }
            let seconds = { (x: CGFloat) in min(max(Double((x - Self.handle) / max(inner, 1)), 0), 1) * model.duration }
            ZStack(alignment: .topLeading) {
                track.frame(width: inner, height: geo.size.height).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).offset(x: Self.handle)
                Color.black.opacity(0.65).frame(width: max(x(model.from) - Self.handle, 0)).offset(x: Self.handle)
                Color.black.opacity(0.65).frame(width: max(geo.size.width - Self.handle - x(model.to), 0)).offset(x: x(model.to))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.effectiveAccent, lineWidth: 2)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75))
                    .frame(width: x(model.to) - x(model.from) + Self.handle * 2).offset(x: x(model.from) - Self.handle)
                Capsule().fill(.white).frame(width: 2).offset(x: x(min(max(model.time, 0), model.duration)) - 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { model.seek(seconds($0.location.x)) })
            .overlay(alignment: .topLeading) {
                grip.offset(x: x(model.from) - Self.handle)
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trim")).onChanged {
                        model.from = min(max(seconds($0.location.x), 0), max(model.to - Self.shortest, 0))
                        model.seek(model.from)
                    })
            }
            .overlay(alignment: .topLeading) {
                grip.offset(x: x(model.to))
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trim")).onChanged {
                        model.to = max(min(seconds($0.location.x), model.duration), min(model.from + Self.shortest, model.duration))
                        model.seek(model.to)
                    })
            }
            .coordinateSpace(name: "trim")
        }
    }

    private var grip: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.effectiveAccent)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75))
            .overlay(Capsule().fill(Color.onAccent).frame(width: 2, height: 16))
            .frame(width: Self.handle)
            .contentShape(Rectangle().inset(by: -4))
            .pointerStyleResize()
    }

    @ViewBuilder private var track: some View {
        if model.isFilm {
            HStack(spacing: 0) {
                ForEach(model.stills.indices, id: \.self) { index in
                    Color.clear.overlay { Image(nsImage: model.stills[index]).resizable().scaledToFill() }.clipped()
                }
            }
            .background(Color.white.opacity(0.07))
        } else {
            Canvas { context, size in
                let step = size.width / CGFloat(max(model.shape.count, 1))
                for (index, value) in model.shape.enumerated() {
                    let height = max(size.height * 0.86 * value, 1.5)
                    context.fill(Path(roundedRect: CGRect(x: CGFloat(index) * step, y: (size.height - height) / 2, width: max(step - 1, 1), height: height), cornerRadius: 1),
                                 with: .color(SystemHue.cpu.color))
                }
            }
            .background(Color.white.opacity(0.07))
        }
    }
}

private extension View {
    func pointerStyleResize() -> some View { onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() } }
}
