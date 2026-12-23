//
//  RecorderController.swift
//  boringNotch
//
//  What the notch, the shortcuts, the menu and AppleScript talk to: starts, pauses and ends recordings, and hands the finished file
//  to the shelf. While recording, the file lives in Cove's Recordings folder beside a note of what is to become of it, so that a
//  recording Cove did not get to finish is finished at the next launch.
//

import AppKit
import AVFoundation
import Combine
import Defaults
import SwiftUI

/// What changes many times a second, apart from the controller so that only the views showing it are redrawn.
@MainActor
final class RecorderReadout: ObservableObject {
    static let historyLength = 60
    @Published fileprivate(set) var elapsed: TimeInterval = 0
    @Published fileprivate(set) var system: [Double] = []
    @Published fileprivate(set) var microphone: [Double] = []
    @Published fileprivate(set) var bytes: Int64 = 0

    fileprivate func reset() { elapsed = 0; system = []; microphone = []; bytes = 0 }
    fileprivate func add(_ levels: CaptureEngine.Levels) {
        system = (system + [levels.system]).suffix(Self.historyLength)
        microphone = (microphone + [levels.microphone]).suffix(Self.historyLength)
    }

    #if DEBUG
    func fill(elapsed: TimeInterval, bytes: Int64, system: [Double], microphone: [Double]) {
        (self.elapsed, self.bytes, self.system, self.microphone) = (elapsed, bytes, system, microphone)
    }
    #endif
}

@MainActor
final class RecorderController: ObservableObject {
    static let shared = RecorderController()

    enum Phase: Equatable {
        case idle, countdown(Int), starting, recording, paused, saving
    }

    enum Problem: Equatable {
        case screenPermission, microphonePermission, cameraPermission
        case failed(String)

        var settingsPane: String? {
            switch self {
            case .screenPermission: return "Privacy_ScreenCapture"
            case .microphonePermission: return "Privacy_Microphone"
            case .cameraPermission: return "Privacy_Camera"
            case .failed: return nil
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var target: CaptureTarget = .systemAudio
    @Published private(set) var problem: Problem?
    @Published private(set) var last: URL?
    @Published private(set) var progress = 0.0
    /// The microphone being recorded, by name; nil when it is off.
    @Published private(set) var microphoneName: String?
    @Published private(set) var microphoneMuted = false
    /// The programme or window being recorded, when it has a name.
    @Published private(set) var subject: String?
    /// What became of the frame just asked for, for as long as the button shows it.
    @Published private(set) var savedFrame: SavedFrame?

    enum SavedFrame { case shelved, failed }

    let readout = RecorderReadout()
    let overlays = RecorderOverlays()

    private var engine: CaptureEngine?
    private var name = ""
    private var timer: Timer?
    private var countdown: Task<Void, Never>?
    private var activity: NSObjectProtocol?
    private var saving: Task<Void, Never>?
    private var ticks = 0
    private var frameNotice: Task<Void, Never>?

    /// Something is being recorded or saved: Cove must not be updated or quit under it.
    var isActive: Bool { phase != .idle }
    var isRunning: Bool { phase == .recording || phase == .paused }
    var hasVideo: Bool { target.source.hasVideo }
    var devicePreview: AVCaptureSession? { engine?.previewSession }

    private init() {
        overlays.onChange = { [weak self] in self?.overlaysChanged() }
    }

    // MARK: Start

    func start(_ target: CaptureTarget, subject: String? = nil, countingDown: Bool = true) {
        guard phase == .idle else { return }
        problem = nil
        self.target = target
        self.subject = subject
        phase = .starting
        Task {
            guard await permitted(target) else { return phase = .idle }
            let seconds = countingDown ? Defaults[.recorderCountdown] : 0
            if seconds > 0 { await count(from: seconds) }
            guard phase == .starting else { return }
            await begin(target)
        }
    }

    private func permitted(_ target: CaptureTarget) async -> Bool {
        if case .device = target {
            guard await AVCaptureDevice.requestAccess(for: .video) else { problem = .cameraPermission; return false }
        } else if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            problem = .screenPermission
            return false
        }
        if Defaults[.recorderMicrophone], await !AVCaptureDevice.requestAccess(for: .audio) {
            problem = .microphonePermission
            return false
        }
        return true
    }

    private func count(from seconds: Int) async {
        phase = .countdown(seconds)
        let panel = CountdownPanel(display: target.display) { [weak self] in self?.cancelCountdown() }
        let task = Task {
            for left in stride(from: seconds, to: 0, by: -1) {
                phase = .countdown(left)
                panel.show(left)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            phase = .starting
        }
        countdown = task
        await task.value
        countdown = nil
        panel.close()
    }

    private func cancelCountdown() {
        guard case .countdown = phase else { return }
        countdown?.cancel()
        phase = .idle
    }

    private func begin(_ target: CaptureTarget) async {
        let options = RecorderOptions.current
        name = String(localized: "Recording at \(RecorderMath.timestamp(Date()))")
        try? FileManager.default.createDirectory(at: RecordingStore.folder, withIntermediateDirectories: true)
        let engine = CaptureEngine(target: target, options: options, folder: RecordingStore.folder, name: name)
        engine.onStop = { [weak self] error in Task { @MainActor in self?.endedByItself(error) } }
        engine.onMicrophoneChange = { [weak self] name in Task { @MainActor in self?.microphoneName = name } }
        engine.onPresenter = { [weak self] on in Task { @MainActor in if on { self?.overlays.hideCamera() } } }
        self.engine = engine
        readout.reset()
        microphoneMuted = false
        microphoneName = options.usesMicrophone ? Microphone.resolve(options.microphone)?.name : nil
        RecordingStore.note(.init(name: name, plan: engine.plan, bitRate: options.audioBitRate, process: getpid()), for: engine.workingURL)
        overlays.begin(target: target, session: nil)
        do {
            try await engine.start(overlays: overlays.windowIDs)
        } catch {
            Log.error("recorder: could not start \(target.source.rawValue): \(error.localizedDescription)")
            RecordingStore.forget(engine.workingURL)
            self.engine = nil
            overlays.end()
            problem = CGPreflightScreenCaptureAccess() ? .failed(error.localizedDescription) : .screenPermission
            phase = .idle
            return
        }
        if let session = engine.previewSession { overlays.showDevice(session) }
        if Defaults[.recorderPreventsSleep] {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording")
        }
        phase = .recording
        Log.notice("recorder: \(target.source.rawValue) started, microphone \(microphoneName ?? "off")")
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard let engine, isRunning else { return }
        let reading = engine.reading()
        if phase == .recording { readout.add(reading.levels) }
        readout.elapsed = reading.elapsed
        ticks += 1
        if ticks % 10 == 0 {
            readout.bytes = (try? engine.workingURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? readout.bytes
            var fresh = engine.workingURL
            fresh.removeAllCachedResourceValues()
        }
        let limit = Defaults[.recorderAutoStop]
        if limit > 0, reading.elapsed >= Double(limit * 60) { stop() }
    }

    // MARK: While recording

    func togglePause() {
        guard isRunning, let engine else { return }
        let pausing = phase == .recording
        engine.setPaused(pausing)
        phase = pausing ? .paused : .recording
    }

    func toggleMicrophoneMute() {
        guard isRunning, microphoneName != nil else { return }
        microphoneMuted.toggle()
        engine?.setMicrophoneMuted(microphoneMuted)
    }

    /// The picture as it is now goes to the shelf as a PNG.
    func saveFrame() {
        guard isRunning, hasVideo else { return }
        guard let frame = engine?.currentFrame() else { return report(.failed) }
        let name = String(localized: "Frame at \(RecorderMath.timestamp(Date()))")
        nonisolated(unsafe) let buffer = frame
        Task.detached(priority: .userInitiated) {
            let url = RecordingStore.savePNG(buffer, name: name)
            await MainActor.run { self.report(url.flatMap(RecordingStore.deliver) == nil ? .failed : .shelved) }
        }
    }

    private func report(_ result: SavedFrame) {
        frameNotice?.cancel()
        savedFrame = result
        frameNotice = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { savedFrame = nil }
        }
    }

    private func overlaysChanged() {
        guard isRunning, let engine else { return }
        let ids = overlays.windowIDs
        Task { await engine.setOverlays(ids) }
    }

    // MARK: Stop

    func stop() {
        if case .countdown = phase { return cancelCountdown() }
        guard isRunning, let engine else { return }
        save(engine)
    }

    private func endedByItself(_ error: Error?) {
        guard isRunning, let engine else { return }
        if let error {
            Log.error("recorder: ended by itself: \(error.localizedDescription)")
            problem = .failed(error.localizedDescription)
        }
        save(engine)
    }

    private func save(_ engine: CaptureEngine) {
        phase = .saving
        progress = 0
        timer?.invalidate()
        timer = nil
        overlays.end()
        saving = Task {
            do {
                try await engine.stop()
                let url = try await RecordingStore.finish(engine.workingURL) { value in
                    Task { @MainActor [weak self] in self?.progress = value }
                }
                Log.notice("recorder: saved \(url.lastPathComponent)")
                last = url
                if Defaults[.recorderTrimsAfterwards] { RecordingEditorController.open(url) }
                else if Defaults[.recorderShowsPreview] { RecordingPreviewPanel.show(url) }
            } catch {
                Log.error("recorder: could not save: \(error.localizedDescription)")
                problem = .failed(error.localizedDescription)
                if error is RecordingWriter.Failure { RecordingStore.forget(engine.workingURL) }
            }
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            self.engine = nil
            microphoneName = nil
            phase = .idle
        }
    }

    /// Before Cove quits: ends a running recording and waits until its file is on the shelf.
    func finishBeforeQuitting() async {
        stop()
        await saving?.value
        if isActive { phase = .idle }   // still starting: nothing has been recorded yet
    }

    /// At log-out there is no time for more than closing the working file.
    func closeFileNow() {
        guard isRunning, let engine else { return }
        let closed = DispatchSemaphore(value: 0)
        Task.detached { try? await engine.stop(); closed.signal() }
        _ = closed.wait(timeout: .now() + 4)
    }

    func dismissProblem() { problem = nil }

    func openPrivacySettings() {
        guard let pane = problem?.settingsPane,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Turning the microphone on asks for it there and then, not when the meeting starts.
    func setMicrophone(_ on: Bool) {
        guard on else { return Defaults[.recorderMicrophone] = false }
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            Defaults[.recorderMicrophone] = granted
            problem = granted ? nil : .microphonePermission
        }
    }

    #if DEBUG
    /// For the snapshots: any state, with nothing being recorded.
    func pose(_ phase: Phase, target: CaptureTarget, microphone: String?, problem: Problem? = nil, subject: String? = nil, savedFrame: SavedFrame? = nil) {
        (self.phase, self.target, microphoneName, self.problem, self.subject, self.savedFrame) = (phase, target, microphone, problem, subject, savedFrame)
    }
    #endif
}

extension CaptureTarget {
    var display: CGDirectDisplayID {
        switch self {
        case .display(let id), .area(let id, _), .applications(_, let id), .windows(_, let id): return id
        case .systemAudio, .device: return NSScreen.withPointer?.displayID ?? CGMainDisplayID()
        }
    }
}

extension NSScreen {
    static var withPointer: NSScreen? { screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main }
    static func with(displayID: CGDirectDisplayID) -> NSScreen? { screens.first { $0.displayID == displayID } }
    var displayID: CGDirectDisplayID? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
}
