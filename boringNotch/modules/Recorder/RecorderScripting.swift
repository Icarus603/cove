//
//  RecorderScripting.swift
//  boringNotch
//
//  The recorder's AppleScript commands (Recorder.sdef): tell application "Cove" to record system audio.
//

import AppKit
import Defaults
import ScreenCaptureKit

/// Runs a command on the main actor, where Cocoa Scripting calls it, and refuses to start a second recording.
class CoveRecorderCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? { MainActor.assumeIsolated { run() } }
    @MainActor func run() -> Any? { nil }

    @MainActor
    func ready() -> Bool {
        guard RecorderController.shared.isActive else { return true }
        fail("Cove is already recording.")
        return false
    }

    @MainActor
    func fail(_ message: String) {
        scriptErrorNumber = errOSAScriptError
        scriptErrorString = message
    }

    /// Looks through what is open before the script is answered.
    @MainActor
    func find(_ pick: @escaping @MainActor (SCShareableContent) -> (CaptureTarget, String)?, orFail message: String) {
        suspendExecution()
        Task { @MainActor in
            let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            if let (target, subject) = content.flatMap(pick) { RecorderController.shared.start(target, subject: subject) } else { fail(message) }
            resumeExecution(withResult: nil)
        }
    }
}

@objc(CoveRecordSystemAudio) final class CoveRecordSystemAudio: CoveRecorderCommand {
    override func run() -> Any? {
        guard ready() else { return nil }
        if let microphone = evaluatedArguments?["microphone"] as? Bool { Defaults[.recorderMicrophone] = microphone }
        RecorderController.shared.start(.systemAudio)
        return nil
    }
}

@objc(CoveRecordScreen) final class CoveRecordScreen: CoveRecorderCommand {
    override func run() -> Any? {
        if ready() { RecorderController.shared.start(.display(CaptureTarget.systemAudio.display)) }
        return nil
    }
}

@objc(CoveRecordArea) final class CoveRecordArea: CoveRecorderCommand {
    override func run() -> Any? {
        if ready() { CaptureChoices.chooseArea() }
        return nil
    }
}

@objc(CoveRecordApplication) final class CoveRecordApplication: CoveRecorderCommand {
    override func run() -> Any? {
        guard ready(), let name = directParameter as? String else { return nil }
        find({ content in
            guard let app = content.applications.first(where: { $0.applicationName.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return nil }
            return (.applications([app.bundleIdentifier], CaptureTarget.systemAudio.display), app.applicationName)
        }, orFail: "No such app is open.")
        return nil
    }
}

@objc(CoveRecordWindow) final class CoveRecordWindow: CoveRecorderCommand {
    override func run() -> Any? {
        guard ready() else { return nil }
        guard let title = directParameter as? String else { CaptureChoices.recordFrontWindow(); return nil }
        find({ content in
            guard let window = CaptureChoices.windows(in: content).first(where: { $0.title == title }) else { return nil }
            return (.windows([window.windowID], CaptureTarget.systemAudio.display), title)
        }, orFail: "No such window is open.")
        return nil
    }
}

@objc(CovePauseRecording) final class CovePauseRecording: CoveRecorderCommand {
    override func run() -> Any? { RecorderController.shared.togglePause(); return nil }
}

@objc(CoveStopRecording) final class CoveStopRecording: CoveRecorderCommand {
    override func run() -> Any? { RecorderController.shared.stop(); return nil }
}

@objc(CoveRecordingState) final class CoveRecordingState: CoveRecorderCommand {
    override func run() -> Any? {
        let recorder = RecorderController.shared
        let name = switch recorder.phase {
        case .idle: "idle"
        case .countdown, .starting: "starting"
        case .recording: "recording"
        case .paused: "paused"
        case .saving: "saving"
        }
        return "\(name) \(Int(recorder.readout.elapsed))"
    }
}
