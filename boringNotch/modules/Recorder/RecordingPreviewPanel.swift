//
//  RecordingPreviewPanel.swift
//  boringNotch
//
//  A finished recording, for a few seconds in the corner of the screen: drag it out, watch it, trim it, show it in the Finder or
//  throw it away. It is on the shelf in any case.
//

import AppKit
import AVFoundation
import SwiftUI

@MainActor
enum RecordingPreviewPanel {
    private static var panel: RecorderPanel?
    private static var hiding: Task<Void, Never>?
    private static let size = NSSize(width: 268, height: 212)

    static func show(_ url: URL) {
        Task {
            let info = await Info.read(url)
            close()
            let visible = (NSScreen.withPointer ?? NSScreen.screens[0]).visibleFrame
            let panel = RecorderPanel(frame: NSRect(x: visible.maxX - size.width - 16, y: visible.minY + 16, width: size.width, height: size.height), level: .statusBar)
            panel.contentView = NSHostingView(rootView: RecordingPreviewView(info: info, close: close, hold: hold).coveAccent())
            panel.orderFrontRegardless()
            self.panel = panel
            hold(false)
        }
    }

    static func close() {
        hiding?.cancel()
        hiding = nil
        panel?.close()
        panel = nil
    }

    /// Stays while the pointer is on it.
    private static func hold(_ held: Bool) {
        hiding?.cancel()
        guard !held else { return }
        hiding = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { close() }
        }
    }

    #if DEBUG
    static func debugView(_ info: Info) -> some View { RecordingPreviewView(info: info, close: {}, hold: { _ in }) }
    #endif

    struct Info {
        let url: URL
        var picture: NSImage?
        var duration: TimeInterval = 0
        var bytes: Int64 = 0

        static func read(_ url: URL) async -> Info {
            var info = Info(url: url)
            let asset = AVURLAsset(url: url)
            info.duration = (try? await asset.load(.duration).seconds) ?? 0
            info.bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if (try? await asset.loadTracks(withMediaType: .video).first) != nil {
                let generator = AVAssetImageGenerator(asset: asset)
                generator.maximumSize = CGSize(width: 520, height: 300)
                generator.appliesPreferredTrackTransform = true
                info.picture = (try? await generator.image(at: .zero).image).map { NSImage(cgImage: $0, size: .zero) }
            }
            return info
        }
    }
}

private struct RecordingPreviewView: View {
    let info: RecordingPreviewPanel.Info
    let close: () -> Void
    let hold: (Bool) -> Void
    @State private var gone = false

    var body: some View {
        VStack(spacing: 8) {
            picture
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { open() }
                .onDrag { NSItemProvider(contentsOf: info.url) ?? NSItemProvider() }
                .overlay(alignment: .topTrailing) { closeButton }   // far from the Trash, which is the other way to be rid of the card
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: info.url.deletingPathExtension().lastPathComponent).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: "\(RecorderMath.clock(info.duration)) · \(info.url.pathExtension.uppercased()) · \(ByteCountFormatter.string(fromByteCount: info.bytes, countStyle: .file))")
                    .font(.notchNumber(size: 10)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                ToolbarIconButton(symbol: "play.fill", help: "Open") { open() }
                ToolbarIconButton(symbol: "scissors", help: "Trim") { RecordingEditorController.open(info.url); close() }
                ToolbarIconButton(symbol: "doc.on.doc", help: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([info.url as NSURL])
                }
                ToolbarIconButton(symbol: "folder", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([info.url]); close() }
                Spacer()
                ToolbarIconButton(symbol: "trash", help: "Move to Trash") { discard() }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .onHover(perform: hold)
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.9))
                .frame(width: 22, height: 22).background(Circle().fill(Color(white: 0.22))).contentShape(Circle())
        }
        .buttonStyle(.plain).help(Text("Close")).padding(6)
    }

    @ViewBuilder private var picture: some View {
        if let image = info.picture {
            Color.black.overlay { Image(nsImage: image).resizable().scaledToFit() }
        } else {
            SystemHue.cpu.color.opacity(0.14).overlay {
                Image(systemName: "waveform").font(.system(size: 34, weight: .medium)).foregroundStyle(SystemHue.cpu.color)
            }
        }
    }

    private func open() {
        FileViewerController.open([info.url])
        close()
    }

    /// To the Trash, where it can be got back, and off the shelf.
    private func discard() {
        ShelfStateViewModel.shared.trash(info.url)
        close()
    }
}
