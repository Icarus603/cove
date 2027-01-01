//
//  RecorderDebug.swift
//  boringNotch
//
//  Debug builds: with COVE_SHOT_RECORDER=<a sound file>,<a film> and COVE_SHOT_DIR set, draws the recorder in each of its states into
//  PNGs, then quits. No window is ever shown and no notch is made, so it can run beside the installed Cove.
//

#if DEBUG
import AppKit
import Defaults
import SwiftUI

@MainActor
enum RecorderDebug {
    /// True when the app was only started to draw: nothing else of it may come up.
    static func runIfRequested() -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard let files = env["COVE_SHOT_RECORDER"], let dir = env["COVE_SHOT_DIR"] else { return false }
        NSApp.setActivationPolicy(.prohibited)
        Task {
            await shots(files: files.split(separator: ",").map { URL(fileURLWithPath: String($0)) }, dir: dir)
            UserDefaults.standard.synchronize()
            exit(0)   // not terminate: quitting puts the system's screenshot settings back, which belong to the Cove that is running
        }
        return true
    }

    /// Overlays have no AppleScript command: a test switches them with the distributed notification "app.cove.recorder.debug".
    static func listen() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("app.cove.recorder.debug"), object: nil, queue: .main) { note in
            let command = note.object as? String
            MainActor.assumeIsolated {
                switch command {
                case "magnifier": RecorderController.shared.overlays.toggleMagnifier()
                case "ring": Defaults[.recorderPointerRing].toggle()
                case "frame": RecorderController.shared.saveFrame()
                case "open": AppModules.present(moduleID: RecorderModule.moduleID)
                case "close": AppDelegate.current?.closeNotchEverywhere()
                case let text? where text.hasPrefix("shot:"):
                    if let view = AppDelegate.current?.window?.contentView { UISnapshot.snapshot(view, to: String(text.dropFirst(5)), backdrop: .darkGray) }
                case let text? where text.hasPrefix("tap:"):
                    // A press and a release sent to Cove's own window, at a point from its top left.
                    let parts = text.dropFirst(4).split(separator: ",").compactMap { Double($0) }
                    guard parts.count == 2, let window = AppDelegate.current?.window else { return }
                    let point = NSPoint(x: parts[0], y: window.frame.height - parts[1])
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(event) }
                    }
                default: break
                }
            }
        }
    }

    private static func shots(files: [URL], dir: String) async {
        await home(dir)
        if ProcessInfo.processInfo.environment["COVE_SHOT_ONLY"] == "home" { return }
        let recorder = RecorderController.shared
        let microphone = Defaults[.recorderMicrophone], chosen = Defaults[.recorderMicrophoneID]
        defer { Defaults[.recorderMicrophone] = microphone; Defaults[.recorderMicrophoneID] = chosen }
        let wave: [Double] = (0..<60).map { index in
            let x = Double(index)
            return 0.35 + 0.3 * abs(sin(x * 0.7)) + 0.2 * sin(x * 0.23)
        }
        let notch = CGSize(width: 640 - 2 * 31, height: RecorderView.contentHeight)
        func tab(_ name: String, wait: Double = 0.6) async { await draw(RecorderView().padding(12), size: CGSize(width: notch.width + 24, height: notch.height + 24), name, dir, wait: wait) }

        Defaults[.recorderMicrophone] = false
        await tab("1-ready-mic-off")
        Defaults[.recorderMicrophone] = true
        Defaults[.recorderMicrophoneID] = ""
        await tab("2-ready-mic-on")
        let sound = Defaults[.recorderSystemAudio], limit = Defaults[.recorderAutoStop], ring = Defaults[.recorderPointerRing]
        (Defaults[.recorderSystemAudio], Defaults[.recorderAutoStop], Defaults[.recorderPointerRing]) = (false, 30, true)
        await tab("2-ready-sound-off")
        (Defaults[.recorderSystemAudio], Defaults[.recorderAutoStop], Defaults[.recorderPointerRing]) = (sound, limit, ring)
        recorder.pose(.idle, target: .systemAudio, microphone: nil, problem: .screenPermission)
        await tab("3-problem")
        recorder.pose(.idle, target: .systemAudio, microphone: nil)
        for source in [RecordingSource.window, .application, .device] {
            RecorderView.debugChoosing = source
            await tab("4-choose-\(source.rawValue)", wait: 2.5)
        }
        RecorderView.debugChoosing = nil
        recorder.readout.fill(elapsed: 3127, bytes: 98_400_000, system: wave, microphone: wave.reversed())
        recorder.pose(.recording, target: .systemAudio, microphone: nil)
        await tab("5-recording-sound")
        await bar("6-bar-mic-off", dir)
        recorder.pose(.recording, target: .applications(["a"], 1), microphone: "MacBook Pro Microphone", subject: "Safari")
        await tab("7-recording-film")
        await bar("8-bar-mic-on", dir)
        for (name, result) in [("shelved", RecorderController.SavedFrame.shelved), ("failed", .failed)] {
            recorder.pose(.recording, target: .display(1), microphone: "MacBook Pro的麥克風", savedFrame: result)
            await tab("7-frame-\(name)")
        }
        recorder.pose(.paused, target: .systemAudio, microphone: "MacBook Pro Microphone")
        await tab("9-paused")
        recorder.pose(.saving, target: .systemAudio, microphone: nil)
        await tab("a-saving")
        recorder.pose(.idle, target: .systemAudio, microphone: nil)
        await draw(RecorderSettings().formStyle(.grouped), size: CGSize(width: 480, height: 1900), "b-settings", dir, dark: false)
        await sidebar(dir)
        for (id, height) in [(PhotosModule.moduleID, 260.0), (PlayerModule.moduleID, 260), (SystemModule.moduleID, 400)] {
            guard let module = AppModules.registry.visibleModules.first(where: { $0.id == id }) else { continue }
            module.activate()
            SystemStore.shared.start()
            await draw(module.makeExpandedView().padding(12), size: CGSize(width: 674, height: height), "e-\(id)", dir, wait: 2.5)
        }
        await draw(HStack(spacing: 12) {
            ForEach([false, true], id: \.self) { on in
                PlayerIconButton(symbol: "shuffle", active: on) {}
                PlayerIconButton(symbol: "repeat.1", active: on) {}
                PlayerIconButton(symbol: "list.bullet.rectangle", size: 11, active: on) {}
                Text(verbatim: "1.5×").font(.system(size: 10, weight: .semibold, design: .monospaced)).frame(minWidth: 30, minHeight: 18).onAccent(on, in: Capsule())
            }
        }, size: CGSize(width: 340, height: 50), "e-switches", dir)
        MarketDetailStore.shared.open("BTCUSDT")
        MarketDetailStore.shared.resume()
        await draw(MarketDetailView(symbol: "BTCUSDT").padding(12), size: CGSize(width: 674, height: 330), "e-market-detail", dir, wait: 4)
        for (index, file) in files.enumerated() {
            await draw(RecordingPreviewPanel.debugView(await .read(file)), size: CGSize(width: 268, height: 212), "c-preview-\(index)", dir)
            let model = RecordingEditorModel(url: file)
            await model.load()
            await draw(RecordingEditorView(model: model), size: index == 0 ? CGSize(width: 720, height: 300) : CGSize(width: 900, height: 660), "d-editor-\(index)", dir)
            model.close()
        }
    }

    /// The Home tab with whatever the Mac is playing, then with nothing playing.
    private static func home(_ dir: String) async {
        let model = BoringViewModel(), music = MusicManager.shared
        model.open()
        func tab(_ name: String, wait: Double) async {
            await draw(HomeModule().makeExpandedView().environmentObject(model).padding(12), size: CGSize(width: 664, height: 170), name, dir, wait: wait)
        }
        await tab("0-home-now", wait: 3)
        music.destroy()
        music.songTitle = "Symphony No. 5 in C-Sharp Minor: IV. Adagietto"
        music.artistName = "Wiener Philharmoniker"
        music.albumArt = HomeNowPlaying.shared.artwork
        music.bundleIdentifier = "com.apple.Music"
        music.songDuration = 605
        music.elapsedTime = 252
        music.timestampDate = Date()
        music.isShuffled = true
        music.isPlaying = true
        await tab("0-home-playing", wait: 1.5)
        // A white cover shows any light edge at the card's corners.
        music.albumArt = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { NSColor.white.setFill(); $0.fill(); return true }
        await tab("0-home-white", wait: 1.5)
        music.isPlaying = false
        await tab("0-home-white-paused", wait: 1.5)
        music.bundleIdentifier = nil
        await tab("0-home-idle", wait: 2)
    }

    /// How much taller the settings sidebar's list is than its room, in a window of the usual size.
    private static func sidebar(_ dir: String) async {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: SettingsView().coveAccent())
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .seconds(1))
        func scrolls(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
        let lines = scrolls(host).map { "x \($0.convert($0.bounds, to: nil).minX) visible \($0.contentView.bounds.height) insets \($0.contentInsets.top)+\($0.contentInsets.bottom) content \($0.documentView?.frame.height ?? 0)" }
        try? lines.joined(separator: "\n").write(toFile: dir + "/sidebar.txt", atomically: true, encoding: .utf8)
    }

    private static func bar(_ name: String, _ dir: String) async {
        let width = 190 + 2 * RecorderMiniBar.wing + 28
        await draw(RecorderMiniBar(notchWidth: 190, notchHeight: 32).frame(width: width), size: CGSize(width: width, height: 32), name, dir)
    }

    private static func draw<V: View>(_ view: V, size: CGSize, _ name: String, _ dir: String, wait: Double = 0.6, dark: Bool = true) async {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = dark ? .black : .windowBackgroundColor
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(dark ? Color.black : .clear).environment(\.colorScheme, dark ? .dark : .light).coveAccent())
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .seconds(wait))
        UISnapshot.snapshot(host, to: "\(dir)/\(name).png", backdrop: dark ? .black : .windowBackgroundColor)
        window.close()
    }
}
#endif
