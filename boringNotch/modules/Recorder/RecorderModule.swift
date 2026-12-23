//
//  RecorderModule.swift
//  boringNotch
//

import KeyboardShortcuts
import NotchKit
import SwiftUI

@MainActor
final class RecorderModule: NotchModule {
    static let moduleID = "builtin.recorder"

    let id = RecorderModule.moduleID
    var title: String { String(localized: "Record") }
    let systemImage = "record.circle"
    let tabOrder = 12   // between the Shelf and the Player

    func makeExpandedView() -> AnyView { AnyView(RecorderView()) }

    /// One height, whether choosing, recording or saving.
    var preferredContentSize: CGSize? { CGSize(width: 640, height: RecorderView.contentHeight) }

    /// Shortcuts and what a crash left behind; once, at launch.
    static func launch() {
        Task.detached(priority: .utility) { await RecordingStore.recover() }
        #if DEBUG
        RecorderDebug.listen()
        #endif
        let recorder = RecorderController.shared
        KeyboardShortcuts.onKeyDown(for: .recorderOpen) { AppModules.present(moduleID: moduleID) }
        KeyboardShortcuts.onKeyDown(for: .recorderStop) { recorder.stop() }
        KeyboardShortcuts.onKeyDown(for: .recorderPause) { recorder.togglePause() }
        KeyboardShortcuts.onKeyDown(for: .recorderSystemAudio) { recorder.start(.systemAudio) }
        KeyboardShortcuts.onKeyDown(for: .recorderScreen) { recorder.start(.display(CaptureTarget.systemAudio.display)) }
        KeyboardShortcuts.onKeyDown(for: .recorderWindow) { CaptureChoices.recordFrontWindow() }
        KeyboardShortcuts.onKeyDown(for: .recorderArea) { CaptureChoices.chooseArea() }
        KeyboardShortcuts.onKeyDown(for: .recorderSaveFrame) { recorder.saveFrame() }
        KeyboardShortcuts.onKeyDown(for: .recorderMagnifier) { recorder.overlays.toggleMagnifier() }
    }
}

/// The closed notch while recording: a dot and the microphone on the left, the time on the right. Both sides are equally wide, so the
/// middle stays on the physical notch.
struct RecorderMiniBar: View {
    static let wing: CGFloat = 58
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    @ObservedObject private var recorder = RecorderController.shared
    @ObservedObject private var readout = RecorderController.shared.readout

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                RecordingDot(isPaused: recorder.phase == .paused)
                Image(systemName: recorder.microphoneName == nil || recorder.microphoneMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(recorder.microphoneName == nil || recorder.microphoneMuted ? 0.4 : 0.9))
            }
            .frame(width: Self.wing)
            Color.clear.frame(width: notchWidth - cornerRadiusInsets.closed.top)
            Group {
                if recorder.phase == .saving {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(RecorderMath.clock(readout.elapsed))
                        .font(.notchNumber(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(recorder.phase == .paused ? 0.5 : 0.95))
                }
            }
            .frame(width: Self.wing)
        }
        .frame(height: notchHeight)
        .transition(.opacity)
    }
}

/// 朱砂 while recording, a hollow ring while paused.
struct RecordingDot: View {
    let isPaused: Bool
    var size: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().fill(SystemHue.alert.color).opacity(isPaused ? 0 : 1)
            Circle().strokeBorder(SystemHue.alert.color, lineWidth: 1.5)
        }
        .frame(width: size, height: size)
    }
}

/// In the menu bar menu: one line to start with, the controls while recording.
struct RecorderMenu: View {
    @ObservedObject private var recorder = RecorderController.shared

    var body: some View {
        if recorder.isRunning {
            Button("Stop Recording") { recorder.stop() }
            Button(recorder.phase == .paused ? "Resume Recording" : "Pause Recording") { recorder.togglePause() }
        } else {
            Button("Record System Audio") { recorder.start(.systemAudio) }.disabled(recorder.isActive)
        }
        Divider()
    }
}
