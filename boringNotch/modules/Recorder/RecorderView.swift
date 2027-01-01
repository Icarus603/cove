//
//  RecorderView.swift
//  boringNotch
//
//  The Record tab: what to record, with the microphone in plain sight; then, while recording, the time, both sounds and the controls.
//  A header, a row of cards and a strip, like the System tab, and the same height throughout.
//

import AVFoundation
import Defaults
import SwiftUI

struct RecorderView: View {
    @ObservedObject private var recorder = RecorderController.shared
    @StateObject private var choices = CaptureChoices()
    @State private var choosing: RecordingSource?
    #if DEBUG
    static var debugChoosing: RecordingSource?
    #endif

    static let spacing: CGFloat = 8
    static let headerHeight: CGFloat = 18
    static let cardHeight: CGFloat = 84
    static let stripHeight: CGFloat = 60
    static let bodyHeight = cardHeight + spacing + stripHeight
    static let contentHeight = headerHeight + spacing + bodyHeight + spacing

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            header.frame(height: Self.headerHeight)
            Group {
                if recorder.isRunning || recorder.phase == .saving {
                    RecordingPane()
                } else if choosing != nil {
                    ChoicePane(choices: choices, back: leaveChoosing)
                } else {
                    VStack(spacing: Self.spacing) {
                        sources.frame(height: Self.cardHeight)
                        HStack(spacing: Self.spacing) {
                            SystemSoundCard()
                            MicrophoneCard()
                            PictureCard()
                        }
                        .frame(height: Self.stripHeight)
                    }
                }
            }
            .frame(height: Self.bodyHeight)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: recorder.isActive) { if recorder.isActive { leaveChoosing() } }
        .onDisappear { choices.stop() }
        #if DEBUG
        .onAppear { if let source = Self.debugChoosing { choosing = source; choices.load(source) } }
        #endif
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let problem = recorder.problem {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(SystemHue.alert.color)
                Text(text(for: problem)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                if problem.settingsPane != nil { link("Open System Settings") { recorder.openPrivacySettings() } }
                link("Dismiss") { recorder.dismissProblem() }
            } else {
                if recorder.isRunning { RecordingDot(isPaused: recorder.phase == .paused, size: 6) }
                else { Circle().fill(Color.white.opacity(0.35)).frame(width: 6, height: 6) }
                Text(status).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if recorder.phase == .idle, let last = recorder.last, FileManager.default.fileExists(atPath: last.path) {
                    link("Last recording") { RecordingEditorController.open(last) }
                }
                Text(verbatim: formatSummary).font(.notchNumber(size: 10, weight: .medium)).foregroundStyle(.secondary)
                if recorder.phase == .idle { StopAfterMenu() }
            }
        }
    }

    private func link(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.9)).underline() }.buttonStyle(.plain)
    }

    private var status: LocalizedStringKey {
        switch recorder.phase {
        case .idle: return "Ready to record"
        case .countdown, .starting: return "Starting…"
        case .recording: return "Recording"
        case .paused: return "Paused"
        case .saving: return "Saving…"
        }
    }

    private func text(for problem: RecorderController.Problem) -> String {
        switch problem {
        case .screenPermission: return String(localized: "Cove needs Screen & System Audio Recording access, for sound too.")
        case .microphonePermission: return String(localized: "Cove has no access to the microphone.")
        case .cameraPermission: return String(localized: "Cove needs Camera access to film an iPhone or iPad.")
        case .failed(let message): return message
        }
    }

    /// The formats this recording uses; both, while it is still open what will be recorded.
    private var formatSummary: String {
        let source = recorder.isActive ? recorder.target.source : choosing
        let audio = source?.hasVideo == true ? Defaults[.recorderAudioFormat].inVideo : Defaults[.recorderAudioFormat]
        let sound = audio.isLossless ? audio.rawValue.uppercased() : "\(audio.rawValue.uppercased()) \(Defaults[.recorderAudioBitRate])"
        if source?.hasVideo == false { return sound }
        return "\(sound) · \(Defaults[.recorderVideoCodec] == .hevc ? "H.265" : "H.264") \(Defaults[.recorderFrameRate]) fps"
    }

    private var sources: some View {
        HStack(spacing: Self.spacing) {
            ForEach(RecordingSource.allCases, id: \.self) { source in
                SourceCard(source: source) { choose(source) }
            }
        }
        .disabled(recorder.isActive)
    }

    private func choose(_ source: RecordingSource) {
        switch source {
        case .systemAudio: recorder.start(.systemAudio)
        case .screen where NSScreen.screens.count == 1: recorder.start(.display(CGMainDisplayID()))
        case .area: CaptureChoices.chooseArea()
        default:
            choices.load(source)
            withAnimation(.smooth(duration: 0.25)) { choosing = source }
        }
    }

    private func leaveChoosing() {
        choices.stop()
        withAnimation(.smooth(duration: 0.25)) { choosing = nil }
    }
}

// MARK: - Pieces

/// The small square a card's symbol sits in, as on the System cards.
private struct Chip: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 16
    /// Filled with the user's accent instead: something is switched on.
    var isOn = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.53, weight: .semibold))
            .foregroundStyle(isOn ? Color.onAccent : color)
            .frame(width: size, height: size)
            .background { if isOn { AccentFill(shape: shape) } else { shape.fill(color.opacity(0.18)) } }
    }
}

private struct SourceCard: View {
    let source: RecordingSource
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                Chip(symbol: source.symbol, color: source.hue.color, size: 34)
                Text(source.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering && isEnabled ? 0.07 : 0)))
            .notchCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
    }
}

/// A sound that is recorded or not: its symbol, which fills with the accent when it is, a line about it and a switch.
private struct SoundSwitchCard<Detail: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(spacing: 9) {
            Chip(symbol: symbol, color: .white.opacity(0.5), size: 32, isOn: isOn)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(isOn ? .primary : .secondary).lineLimit(1)
                detail.font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 2)
            Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchCard()
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

/// The switch is for films; recording the Mac's sound by itself always has it.
private struct SystemSoundCard: View {
    @Default(.recorderSystemAudio) private var isOn

    var body: some View {
        SoundSwitchCard(symbol: isOn ? "speaker.wave.2.fill" : "speaker.slash.fill", title: "Mac's sound", isOn: $isOn) {
            Text(isOn ? "Recorded" : "Not with a picture")
        }
        .help(Text("Record the sound along with the picture"))
    }
}

private struct MicrophoneCard: View {
    @ObservedObject private var recorder = RecorderController.shared
    @Default(.recorderMicrophone) private var isOn
    @Default(.recorderMicrophoneID) private var chosen
    @State private var devices: [Microphone] = []

    private var inUse: Microphone? { Microphone.resolve(chosen.isEmpty ? .automatic : .device(chosen), among: devices) }

    var body: some View {
        SoundSwitchCard(symbol: isOn ? "mic.fill" : "mic.slash.fill", title: "Microphone", isOn: Binding(get: { isOn }, set: { recorder.setMicrophone($0) })) {
            if isOn { picker } else { Text("Not recorded") }
        }
        .onAppear { devices = Microphone.all() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification).merge(with: NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)).receive(on: DispatchQueue.main)) { _ in
            devices = Microphone.all()
        }
    }

    private var picker: some View {
        Menu {
            Button { chosen = "" } label: { mark("Automatic", chosen.isEmpty) }
            Divider()
            ForEach(devices.filter { $0.kind != .virtual }) { device in item(device) }
            let virtual = devices.filter { $0.kind == .virtual }
            if !virtual.isEmpty { Section("Virtual, no voice of their own") { ForEach(virtual) { item($0) } } }
        } label: {
            HStack(spacing: 4) {
                if inUse?.kind == .bluetooth { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SystemHue.alert.color) }
                Text(verbatim: inUse?.name ?? "—").lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .font(.system(size: 10)).foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
        .help(inUse?.kind == .bluetooth ? Text("Using a Bluetooth headset's microphone makes everything you hear in it dull.") : Text("Microphone"))
    }

    private func item(_ device: Microphone) -> some View {
        Button { chosen = device.id } label: { mark("\(device.name)", chosen == device.id) }
    }

    @ViewBuilder private func mark(_ title: LocalizedStringKey, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

/// For films: what is in the picture besides the picture.
private struct PictureCard: View {
    @Default(.recorderCursor) private var cursor
    @Default(.recorderPointerRing) private var ring

    var body: some View {
        HStack(spacing: 0) {
            OptionButton(symbol: "cursorarrow", title: "Pointer", isOn: cursor) { cursor.toggle() }
            OptionButton(symbol: "cursorarrow.rays", title: "Ring", isOn: ring) { ring.toggle() }
                .help(Text("A ring round the pointer that shows clicks"))
            CameraMenu()
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchCard()
    }
}

/// Beside the formats, as it holds for every recording.
private struct StopAfterMenu: View {
    @Default(.recorderAutoStop) private var minutes

    var body: some View {
        Menu {
            Picker("Stop after", selection: $minutes) {
                Text("Never").tag(0)
                ForEach([5, 15, 30, 45, 60, 90, 120, 180], id: \.self) { Text("\($0) minutes").tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(verbatim: "·")
                Image(systemName: "timer").font(.system(size: 10, weight: .medium))
                Text(minutes == 0 ? "Stop after" : "\(minutes) min")
                Image(systemName: "chevron.down").font(.system(size: 6.5, weight: .bold))
            }
            .font(.notchNumber(size: 10, weight: .medium))
            .foregroundStyle(minutes == 0 ? .secondary : .primary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

private struct OptionLabel: View {
    let symbol: String
    let title: LocalizedStringKey
    let isOn: Bool
    /// Something to press rather than a switch: never dimmed as if it were off.
    var isAction = false
    var opensMenu = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? Color.onAccent : Color.white.opacity(isAction ? 0.85 : 0.4))
                .frame(width: 34, height: 21)
                .background { if isOn { AccentFill(shape: Capsule()) } }
            HStack(spacing: 2) {
                Text(title)
                if opensMenu { Image(systemName: "chevron.down").font(.system(size: 6, weight: .bold)) }
            }
        }
        .modifier(OptionTitle(isOn: isOn || isAction))
    }
}

private struct OptionTitle: ViewModifier {
    let isOn: Bool
    func body(content: Content) -> some View {
        content.font(.system(size: 10, weight: .medium)).foregroundStyle(isOn ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
    }
}

private struct OptionButton: View {
    let symbol: String
    let title: LocalizedStringKey
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { OptionLabel(symbol: symbol, title: title, isOn: isOn) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Your camera, or a connected iPhone's screen, in a window over what is being filmed.
private struct CameraMenu: View {
    @ObservedObject private var overlays = RecorderController.shared.overlays

    var body: some View {
        Menu {
            let cameras = RecorderOverlays.cameras()
            if cameras.isEmpty { Text("No camera found") }
            ForEach(cameras, id: \.uniqueID) { camera in
                Button { overlays.toggleCamera(camera) } label: {
                    if overlays.cameraID == camera.uniqueID { Label(camera.localizedName, systemImage: "checkmark") } else { Text(verbatim: camera.localizedName) }
                }
            }
            let devices = CaptureChoices.devices()
            if !devices.isEmpty {
                Divider()
                ForEach(devices, id: \.uniqueID) { device in
                    Button { overlays.toggleDevice(device) } label: {
                        if overlays.showsDevice { Label(device.localizedName, systemImage: "checkmark") } else { Text(verbatim: device.localizedName) }
                    }
                }
            }
        } label: { OptionLabel(symbol: "web.camera.fill", title: "Camera", isOn: overlays.cameraID != nil || overlays.showsDevice, opensMenu: true) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

// MARK: - Choosing

private struct ChoicePane: View {
    @ObservedObject var choices: CaptureChoices
    let back: () -> Void
    @Default(.recorderDeviceMuted) private var muted
    @Default(.recorderDevicePreset) private var preset
    @Default(.recorderPointerRing) private var ring
    @ObservedObject private var overlays = RecorderController.shared.overlays

    /// One window by itself is filmed without anything over it.
    private var leavesOverlaysOut: Bool {
        choices.source == .window && choices.selected.count == 1 && (ring || overlays.cameraID != nil || overlays.showsDevice)
    }

    private static let barHeight: CGFloat = 28

    var body: some View {
        VStack(spacing: RecorderView.spacing) {
            Group {
                if choices.choices.isEmpty {
                    VStack(spacing: 6) {
                        if choices.isLoading { ProgressView().controlSize(.small) }
                        else { Text(choices.source == .device ? "Connect an iPhone or iPad with a cable and unlock it." : "Nothing to record is open.").font(.callout).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .notchCard()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: RecorderView.spacing) {
                            ForEach(choices.choices) { choice in
                                ChoiceCard(choice: choice, symbol: choices.source.symbol, isSelected: choices.selected.contains(choice.id)) { choices.toggle(choice.id) }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            bar.frame(height: Self.barHeight)
        }
        .environment(\.colorScheme, .dark)
    }

    private var bar: some View {
        HStack(spacing: 8) {
            ToolbarPillButton(title: "Back", symbol: "chevron.left", action: back)
            if choices.source == .device {
                Picker("Quality", selection: $preset) {
                    Text("Low").tag(CaptureTarget.DevicePreset.low)
                    Text("Medium").tag(CaptureTarget.DevicePreset.medium)
                    Text("High").tag(CaptureTarget.DevicePreset.high)
                }
                .labelsHidden().fixedSize()
                Toggle("Without its sound", isOn: $muted).toggleStyle(.checkbox).font(.system(size: 11))
                    .help(Text("While you are on a call on the phone, its sound cannot be recorded"))
            } else {
                Button { choices.load(choices.source) } label: { ToolbarPillLabel(title: "Refresh", symbol: "arrow.clockwise") }.buttonStyle(.plain)
            }
            Spacer()
            if leavesOverlaysOut { Text("Ring and camera are not in a single window's picture").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
            if choices.selected.count > 1 { Text("\(choices.selected.count) selected").font(.notchNumber(size: 11)).foregroundStyle(.secondary) }
            ToolbarPillButton(title: "Record", symbol: "record.circle", prominent: true) {
                if let target = choices.target { RecorderController.shared.start(target, subject: choices.subject) }
            }
            .disabled(choices.selected.isEmpty)
        }
    }
}

private struct ChoiceCard: View {
    let choice: CaptureChoices.Choice
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if let picture = choice.picture {
                        Image(nsImage: picture).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else if let icon = choice.icon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 46, height: 46)
                    } else {
                        Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 4) {
                    if choice.picture != nil, let icon = choice.icon { Image(nsImage: icon).resizable().frame(width: 13, height: 13) }
                    Text(verbatim: choice.title).font(.system(size: 10, weight: .medium)).lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(8)
            .frame(width: 142)
            .frame(maxHeight: .infinity)
            .notchCard()
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(isSelected ? 0.8 : 0), lineWidth: 1.5))
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.onAccent)
                        .frame(width: 18, height: 18).background(AccentFill(shape: Circle())).padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: [choice.title, choice.detail].compactMap { $0 }.joined(separator: " · ")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Recording

private struct RecordingPane: View {
    @ObservedObject private var recorder = RecorderController.shared
    @ObservedObject private var readout = RecorderController.shared.readout
    @ObservedObject private var overlays = RecorderController.shared.overlays
    @Default(.recorderPointerRing) private var ring

    private var isPaused: Bool { recorder.phase == .paused }
    private var source: RecordingSource { recorder.target.source }

    var body: some View {
        HStack(spacing: RecorderView.spacing) {
            timeCard
            VStack(spacing: RecorderView.spacing) {
                SoundCard(symbol: "speaker.wave.2.fill", title: "Mac's sound", hue: .cpu, values: readout.system, isLive: recorder.phase == .recording, state: systemState)
                SoundCard(symbol: recorder.microphoneName == nil || recorder.microphoneMuted ? "mic.slash.fill" : "mic.fill", title: "Microphone",
                          hue: .memory, values: readout.microphone, isLive: recorder.phase == .recording, state: microphoneState,
                          action: recorder.microphoneName == nil ? nil : (recorder.microphoneMuted ? "Unmute" : "Mute", { recorder.toggleMicrophoneMute() }))
                if source.hasVideo { tools.frame(height: 48) }
            }
        }
    }

    private var systemState: SoundCard.State {
        if source.hasVideo, !Defaults[.recorderSystemAudio], source != .device { return .off("Not recorded") }
        return .on(nil)
    }

    private var microphoneState: SoundCard.State {
        guard let name = recorder.microphoneName else { return .off("Off, not recorded") }
        return recorder.microphoneMuted ? .off("Muted") : .on(name)
    }

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Chip(symbol: source.symbol, color: source.hue.color)
                Text(source.title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                if let subject = recorder.subject {
                    Text(verbatim: "· \(subject)").font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(RecorderMath.clock(readout.elapsed))
                    .font(.notchNumber(size: 40, weight: .semibold))
                    .foregroundStyle(isPaused ? .secondary : .primary)
                Text(verbatim: ByteCountFormatter.string(fromByteCount: readout.bytes, countStyle: .file))
                    .font(.notchNumber(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if recorder.phase == .saving {
                ProgressView(value: recorder.progress).progressViewStyle(.linear).frame(height: ToolbarMetrics.height)
            } else {
                HStack(spacing: 8) {
                    ControlButton(symbol: "stop.fill", title: "Stop", tint: SystemHue.alert.color, prominent: true) { recorder.stop() }
                    ControlButton(symbol: isPaused ? "play.fill" : "pause.fill", title: isPaused ? "Resume" : "Pause", tint: .white, prominent: false) { recorder.togglePause() }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .notchCard()
    }

    private var tools: some View {
        HStack(spacing: 0) {
            frameButton
            if source.showsOverlays || recorder.target.isSeveralWindows {
                OptionButton(symbol: "cursorarrow.rays", title: "Ring", isOn: ring) { ring.toggle() }
                    .help(Text("Ring round the pointer"))
                OptionButton(symbol: "plus.magnifyingglass", title: "Magnifier", isOn: overlays.magnifies) { overlays.toggleMagnifier() }
                CameraMenu()
            }
            if source == .device, let session = recorder.devicePreview {
                OptionButton(symbol: "iphone", title: "Preview", isOn: overlays.showsDevice) { overlays.showsDevice ? overlays.hideDevice() : overlays.showDevice(session) }
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .notchCard()
    }

    /// Says for a moment where the frame went, or that there is none.
    private var frameButton: some View {
        Button { recorder.saveFrame() } label: {
            switch recorder.savedFrame {
            case nil: OptionLabel(symbol: "camera.viewfinder", title: "Save frame", isOn: false, isAction: true)
            case .shelved: OptionLabel(symbol: "checkmark", title: "On the shelf", isOn: true)
            case .failed: OptionLabel(symbol: "exclamationmark.triangle.fill", title: "Not saved", isOn: false, isAction: true)
            }
        }
        .buttonStyle(.plain)
        .help(Text("Save this frame"))
        .animation(.easeOut(duration: 0.15), value: recorder.savedFrame)
    }
}

/// Large enough to hit without looking: half a card wide, and the whole of it answers.
private struct ControlButton: View {
    let symbol: String
    let title: LocalizedStringKey
    let tint: Color
    let prominent: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(Capsule().fill(prominent ? tint.opacity(hovering ? 0.34 : 0.24) : Color.white.opacity(hovering ? 0.16 : 0.10)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// One of the two sounds: its last few seconds, or, in words, that it is not being recorded.
private struct SoundCard: View {
    enum State { case on(String?), off(LocalizedStringKey) }
    let symbol: String
    let title: LocalizedStringKey
    let hue: SystemHue
    let values: [Double]
    /// Paused or saving, the last seconds stay but fade: nothing is being heard.
    let isLive: Bool
    let state: State
    var action: (LocalizedStringKey, () -> Void)?

    private var isOn: Bool { if case .on = state { true } else { false } }

    var body: some View {
        HStack(spacing: 8) {
            Chip(symbol: symbol, color: isOn ? hue.color : .white.opacity(0.4), size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                switch state {
                case .on(let name): if let name { Text(verbatim: name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(Text(verbatim: name)) }
                case .off(let text): Text(text).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 126, alignment: .leading)
            if isOn { Bars(values: values, color: hue.color).opacity(isLive ? 1 : 0.35) } else { Spacer(minLength: 0) }
            if let action {
                Button(action: action.1) { Text(action.0).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.9)).padding(.horizontal, 9).frame(height: 22)
                    .background(Capsule().fill(Color.white.opacity(0.12))).contentShape(Capsule()) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchCard()
    }

    /// Loudness, newest at the right, mirrored about the middle: as many of the last seconds as there is room for.
    private struct Bars: View {
        let values: [Double]
        let color: Color

        var body: some View {
            Canvas { context, size in
                let step: CGFloat = 2.5
                let values = values.suffix(Int(size.width / step))
                for (index, value) in values.enumerated() {
                    let height = max(size.height * value, 1.5)
                    let x = size.width - CGFloat(values.count - index) * step
                    context.fill(Path(roundedRect: CGRect(x: x, y: (size.height - height) / 2, width: step - 1, height: height), cornerRadius: 1), with: .color(color))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }
}
