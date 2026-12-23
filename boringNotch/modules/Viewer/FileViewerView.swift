//
//  FileViewerView.swift
//  boringNotch
//
//  One file filling its window: a picture, a video with its controls over it, or a piece of music with its cover. The arrows go
//  on through the folder. Controls, info panel and editor are the photo viewer's and the video player's.
//

import AppKit
import SwiftUI

struct FileViewerView: View {
    /// Read again when the window buttons are measured, so the controls beside them follow.
    @ObservedObject private var chrome = ImmersiveChrome.Metrics.shared
    @ObservedObject var model: FileViewerModel
    @ObservedObject var engine: PlayerEngine

    @State private var isFullScreen = false
    @State private var lastPoint: CGPoint?
    @FocusState private var focused: Bool

    private var showsControls: Bool {
        if model.showInfo || model.chromeVisible { return true }
        return model.content == .video && !engine.isPlaying
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Color.black
                content
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    if model.content == .video { transport.background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)) }
                }
                .opacity(showsControls ? 1 : 0)
                HStack {
                    arrow("chevron.left", offset: -1)
                    Spacer()
                    arrow("chevron.right", offset: 1)
                }
                .padding(.horizontal, 10)
                .opacity(showsControls && model.files.count > 1 ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if model.showInfo {
                infoPanel.transition(.move(edge: .trailing))
            }
        }
        .overlay {
            if model.isEditing, let photo = model.photo {
                PhotoEditorView(file: photo, window: model.window, onClose: { model.isEditing = false; focused = true },
                                onExported: { model.showSaved($0); focused = true })
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(Color.white)   // always a dark surface: never a (possibly dark) accent colour
        .animation(.easeInOut(duration: 0.2), value: showsControls)
        .animation(.easeInOut(duration: 0.2), value: model.showInfo)
        .animation(.easeInOut(duration: 0.15), value: model.isEditing)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onChange(of: model.url) { _, url in model.window?.title = url.lastPathComponent }
        .onChange(of: engine.state) { _, state in if state == .playing { model.poke() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { if $0.object as? NSWindow === model.window { isFullScreen = true } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { if $0.object as? NSWindow === model.window { isFullScreen = false } }
        .onContinuousHover { phase in
            // Only a pointer that really moved counts; a view laid out again under a resting pointer must not call the controls back.
            guard case .active(let point) = phase else { return }
            defer { lastPoint = point }
            if let last = lastPoint, hypot(point.x - last.x, point.y - last.y) < 2 { return }
            model.poke()
        }
        .onKeyPress { press in handleKey(press) }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch model.content {
        case .loading:
            ProgressView().controlSize(.large).tint(.white)
        case .failed(let reason):
            failure(reason)
        case .image:
            if let photo = model.photo, let image = model.image {
                if model.isTransparent { CheckerGround() }
                if model.isGIF {
                    AnimatedImageView(url: photo.url).id(photo)
                        .frame(maxWidth: CGFloat(photo.width), maxHeight: CGFloat(photo.height))
                } else {
                    PhotoZoomView(url: photo.url, pixelSize: CGSize(width: photo.width, height: photo.height), preview: image,
                                  controller: model.zoomer, enlargesSmall: false)
                        .id(photo)
                }
            }
        case .video:
            VideoSurface(player: engine.player)
            // A tap plays or pauses; a double tap goes full screen (and back), as in any video player.
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count: 2) { model.window?.toggleFullScreen(nil) }
                .onTapGesture { engine.togglePlayPause() }
            if case .failed(let reason) = engine.state { failure(reason) }
        case .audio:
            music
        }
    }

    private func failure(_ reason: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 32)).foregroundStyle(Color.coveWarning)
            Text(reason).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(30)
    }

    private var music: some View {
        VStack(spacing: 0) {
            Spacer(minLength: ImmersiveChrome.titleBarBand)
            Group {
                if let art = model.artwork {
                    Image(nsImage: art).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Color.white.opacity(0.08)
                        .overlay { Image(systemName: "waveform").font(.system(size: 64)).foregroundStyle(.white.opacity(0.6)) }
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .frame(maxWidth: 420, maxHeight: 420)
            .padding(.horizontal, 56)
            VStack(spacing: 3) {
                Text(model.media?.title ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(model.media?.detail ?? "").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 24).padding(.top, 16)
            Spacer(minLength: 0)
            if case .failed(let reason) = engine.state { Text(reason).font(.callout).foregroundStyle(Color.coveWarning).padding(.horizontal, 24) }
            transport
        }
        .foregroundStyle(.white)
    }

    // MARK: Controls

    /// The popped-out video's row: the name clear of the window buttons, the tools at the right.
    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(model.url.lastPathComponent).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle).shadow(radius: 3)
            if model.files.count > 1 {
                Text(verbatim: "\(model.index + 1) / \(model.files.count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.7)).shadow(radius: 3).fixedSize()
            }
            Spacer(minLength: 8)
            if model.content == .video || model.content == .audio { PlayerOptionsMenus(engine: engine) }
            PlayerIconButton(symbol: model.showInfo ? "info.circle.fill" : "info.circle", help: "Info") { model.showInfo.toggle() }
            if model.canEdit {
                ToolbarPillButton(title: "Edit", symbol: "slider.horizontal.3", prominent: true) { model.isEditing = true }
                    .fixedSize()
                    .help(Text("Edit this photo (E)"))
            }
        }
        .foregroundStyle(.white)
        .frame(height: ToolbarMetrics.height)
        .padding(.leading, isFullScreen ? 16 : ImmersiveChrome.leadingInsetForButtons + 8)
        .padding(.trailing, 16)
        .padding(.top, ImmersiveChrome.controlsTopInset)
        .padding(.bottom, 18)
        .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var transport: some View {
        VStack(spacing: 4) {
            ScrubBar(engine: engine)
            ZStack {
                HStack(spacing: 14) {
                    PlayerIconButton(symbol: "gobackward.10", size: 14, help: "Back 10 seconds") { engine.skip(by: -10) }
                    Button { engine.togglePlayPause() } label: {
                        Image(systemName: engine.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 34)).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .help(Text(LocalizedStringKey(engine.isPlaying ? "Pause" : "Play")))
                    PlayerIconButton(symbol: "goforward.10", size: 14, help: "Forward 10 seconds") { engine.skip(by: 10) }
                }
                HStack {
                    VolumeControl(engine: engine, barWidth: 60)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 8).padding(.top, 20)
    }

    private func arrow(_ symbol: String, offset: Int) -> some View {
        Button { model.step(offset) } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 56).background(Circle().fill(Color.black.opacity(0.45)).frame(width: 36, height: 36))
        }
        .buttonStyle(.plain)
        .opacity(model.canStep(offset) ? 1 : 0.25)
        .disabled(!model.canStep(offset))
    }

    // MARK: Keys

    /// The photo viewer's keys for a picture, the popped-out video's for video and sound; N and P step in both.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard !model.isEditing, press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
        model.poke()
        let plays = model.content == .video || model.content == .audio
        switch press.key {
        case .leftArrow: if plays { engine.skip(by: -5) } else { model.step(-1) }; return .handled
        case .rightArrow: if plays { engine.skip(by: 5) } else { model.step(1) }; return .handled
        case .upArrow where plays: engine.isMuted = false; engine.volume = min(engine.volume + 0.05, 1); return .handled
        case .downArrow where plays: engine.volume = max(engine.volume - 0.05, 0); return .handled
        case .space where plays: engine.togglePlayPause(); return .handled
        case .escape:
            if model.content == .image, model.zoomer.isZoomed { model.zoomer.fit() }
            else if isFullScreen { model.window?.toggleFullScreen(nil) }
            else { model.window?.performClose(nil) }
            return .handled
        default: break
        }
        switch press.characters {
        case "n": model.step(1); return .handled
        case "p": model.step(-1); return .handled
        case "i": model.showInfo.toggle(); return .handled
        case "f": model.window?.toggleFullScreen(nil); return .handled
        case "m" where plays: engine.isMuted.toggle(); return .handled
        case "e" where model.canEdit: model.isEditing = true; return .handled
        default: break
        }
        guard model.content == .image else { return .ignored }
        switch press.characters {
        case "+", "=": model.zoomer.zoom(by: 1.25)
        case "-": model.zoomer.zoom(by: 0.8)
        case "0": model.zoomer.fit()
        case "1": model.zoomer.actualSize()
        case "2": model.zoomer.toggleFillHeight()
        default: return .ignored
        }
        return .handled
    }

    // MARK: Info

    private var infoPanel: some View {
        HStack(spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Info").font(.headline)
                    Spacer()
                    Button { model.showInfo = false } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(Text("Close Info"))
                }
                .frame(height: ToolbarMetrics.height)
                row("Name", model.url.lastPathComponent)
                if let photo = model.photo {
                    row("Taken", photo.taken.formatted(date: .long, time: .standard))
                    row("Dimensions", "\(photo.width) × \(photo.height)")
                    row("File size", ByteCountFormatter.string(fromByteCount: photo.size, countStyle: .file))
                } else if let media = model.media {
                    row("Length", PlayerFormat.clock(engine.duration))
                    if let size = model.mediaSize { row("Dimensions", "\(Int(size.width)) × \(Int(size.height))") }
                    row("File size", ByteCountFormatter.string(fromByteCount: media.fileSize, countStyle: .file))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Folder").font(.caption).foregroundStyle(.secondary)
                    Text(model.url.deletingLastPathComponent().path).font(.system(size: 11)).textSelection(.enabled).lineLimit(4)
                }
                Button { NSWorkspace.shared.activateFileViewerSelecting([model.url]) } label: { Label("Show in Finder", systemImage: "folder") }
                    .controlSize(.small)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, ImmersiveChrome.controlsTopInset)
            .padding(.bottom, 14)
            .frame(width: 260)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color(white: 0.11))
            .foregroundStyle(.white)
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12)).textSelection(.enabled)
        }
    }
}

/// Behind a picture with clear parts: greys that black and white both stand out from.
private struct CheckerGround: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = 12
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.52)))
            var squares = Path()
            for row in 0...Int(size.height / side) {
                for column in stride(from: row % 2, through: Int(size.width / side), by: 2) {
                    squares.addRect(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
                }
            }
            context.fill(squares, with: .color(Color(white: 0.58)))
        }
    }
}
