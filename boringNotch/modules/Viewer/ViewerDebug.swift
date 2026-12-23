//
//  ViewerDebug.swift
//  boringNotch
//
//  Debug builds only: COVE_SHOT_VIEWER=<folder of fixtures> opens each file in the real viewer window, on screen, captures it
//  and writes what was measured to viewer.txt.
//

#if DEBUG
import AppKit
import SwiftUI

@MainActor
enum ViewerDebug {
    static func run(fixtures: URL, dir: String) async {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { lines.append("\(ok ? "ok  " : "FAIL") \(name) \(detail)") }
        func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func until(_ limit: Double = 6, _ done: () -> Bool) async { for _ in 0..<Int(limit / 0.05) where !done() { await sleep(0.05) } }
        func open(_ urls: [URL]) async -> FileViewerController? {
            let count = FileViewerController.open.count
            FileViewerController.open(urls)
            await until { FileViewerController.open.count > count }
            guard FileViewerController.open.count > count, let made = FileViewerController.open.last else { return nil }
            made.model.engine.volume = 0
            await until { made.model.content != .loading }
            return made
        }
        /// A window still zooming open comes out small: taken again until it is whole.
        func capture(_ window: NSWindow, _ name: String) async {
            let path = "\(dir)/viewer-\(name).png"
            for _ in 0..<6 {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l\(window.windowNumber)", path]
                try? p.run(); p.waitUntilExit()
                if let rep = NSImageRep(contentsOfFile: path), CGFloat(rep.pixelsWide) >= window.frame.width * window.backingScaleFactor - 2 { return }
                await sleep(0.4)
            }
            check("capture of \(name)", false)
        }
        func close(_ viewer: FileViewerController) async {
            viewer.debugWindow.close()
            await until { !FileViewerController.open.contains { $0 === viewer } }
        }
        let files = ((try? FileManager.default.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        // COVE_SHOT_VIEWER_PANELS=1: only the checks and the panels, not every file.
        let panelsOnly = ProcessInfo.processInfo.environment["COVE_SHOT_VIEWER_PANELS"] != nil
        for file in files where !panelsOnly && ViewerFiles.kind(opening: file) != nil {
            guard let viewer = await open([file]) else { check("opens \(file.lastPathComponent)", false); continue }
            await sleep(1.2)
            let model = viewer.model
            check(file.lastPathComponent, true, "\(model.content) window=\(viewer.debugWindow.frame.size) photo=\(model.photo.map { "\($0.width)x\($0.height)" } ?? "-") clear=\(model.isTransparent) files=\(model.files.count) engine=\(model.engine.state) t=\(model.engine.time)")
            await capture(viewer.debugWindow, file.lastPathComponent)
            await close(viewer)
        }
        check("closing lets every window go", FileViewerController.open.isEmpty)
        check("the Dock icon goes with the last window", NSApp.activationPolicy() == .accessory)

        let visual = files.filter { ViewerFiles.kind(of: $0)?.isVisual == true }
        if let first = visual.first, let viewer = await open([first]) {
            await until { viewer.model.files.count > 1 }
            check("a picture goes on through its folder", viewer.model.files.count == visual.count, "\(viewer.model.files.count)/\(visual.count)")
            viewer.model.step(1)
            await until { viewer.model.content != .loading }
            check("stepping shows the next one", viewer.model.index == 1, viewer.model.url.lastPathComponent)
            viewer.model.showInfo = true
            await sleep(0.8)
            await capture(viewer.debugWindow, "info")
            viewer.model.showInfo = false
            if let photo = viewer.model.files.first(where: { $0.pathExtension == "jpg" }) {
                while viewer.model.url != photo, viewer.model.canStep(1) { viewer.model.step(1); await until { viewer.model.content != .loading } }
                viewer.model.isEditing = true
                await sleep(1.5)
                await capture(viewer.debugWindow, "editor")
                viewer.model.isEditing = false
            }
            let count = FileViewerController.open.count
            FileViewerController.open([viewer.model.url])
            await sleep(0.5)
            check("a file already open comes forward", FileViewerController.open.count == count)
            await close(viewer)
        }
        if let video = files.first(where: { $0.pathExtension == "mp4" }), let song = files.first(where: { $0.pathExtension == "mp3" }),
           let one = await open([video, song]) {
            check("files opened together share a window", one.model.files == [video, song])
            await until { one.model.engine.isPlaying }
            check("a video plays when opened", one.model.engine.isPlaying)
            if let two = await open([song]) {
                await until { two.model.engine.isPlaying }
                check("the one started last plays, the other pauses", two.model.engine.isPlaying && one.model.engine.state == .paused, "\(one.model.engine.state) \(two.model.engine.state)")
                await close(two)
                check("closing stops the sound", two.model.engine.state == .stopped)
            }
            await close(one)
        }
        check("nothing went into the user's libraries", !PlayerLibrary.shared.items.contains { $0.path.hasPrefix(fixtures.path) })
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        settings.contentView = NSHostingView(rootView: Form { DefaultViewerSection() }.formStyle(.grouped).coveAccent())
        settings.center()
        settings.makeKeyAndOrderFront(nil)
        await sleep(0.6)
        await capture(settings, "settings")
        settings.close()
        for group in DefaultViewer.Group.allCases { lines.append("default for \(group): \(DefaultViewer.isDefault(group))") }
        try? lines.joined(separator: "\n").write(toFile: dir + "/viewer.txt", atomically: true, encoding: .utf8)
    }
}
#endif
