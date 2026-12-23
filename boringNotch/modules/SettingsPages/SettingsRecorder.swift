//
//  SettingsRecorder.swift
//  boringNotch
//

import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct RecorderSettings: View {
    @Default(.recorderAudioFormat) private var audioFormat
    @Default(.recorderAudioBitRate) private var audioBitRate
    @Default(.recorderMicrophoneID) private var microphoneID
    @Default(.recorderEchoCancellation) private var echoCancellation
    @Default(.recorderDucking) private var ducking
    @Default(.recorderVideoFormat) private var videoFormat
    @Default(.recorderVideoCodec) private var videoCodec
    @Default(.recorderVideoQuality) private var videoQuality
    @Default(.recorderFrameRate) private var frameRate
    @Default(.recorderFullResolution) private var fullResolution
    @Default(.recorderHDR) private var hdr
    @Default(.recorderAlpha) private var alpha
    @Default(.recorderBackground) private var background
    @Default(.recorderCustomBackground) private var customBackground
    @Default(.recorderBlockedApps) private var blockedApps
    @Default(.recorderCountdown) private var countdown
    @Default(.recorderPresenterDelay) private var presenterDelay
    @Default(.recorderFolder) private var folder
    @State private var microphones: [Microphone] = []

    var body: some View {
        Form {
            saving
            sound
            picture
            contents
            behaviour
            blocked
        }
        .onAppear { microphones = Microphone.all() }
    }

    private var saving: some View {
        Section {
            LabeledContent("Save recordings to") {
                HStack(spacing: 8) {
                    Text(verbatim: folder.isEmpty ? String(localized: "Shelf") : (folder as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Choose…", action: chooseFolder)
                    if !folder.isEmpty { Button("Use the shelf") { folder = "" } }
                }
            }
        } header: { Text("General") } footer: {
            Text(folder.isEmpty ? "A recording is deleted when it is removed from the shelf. Choose a folder to keep them all." : "Recordings are kept in this folder and also appear on the shelf.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var sound: some View {
        Section {
            Picker("Format", selection: $audioFormat) {
                Text(verbatim: "AAC").tag(RecorderAudioFormat.aac)
                Text(verbatim: "MP3").tag(RecorderAudioFormat.mp3)
                Text("Apple Lossless").tag(RecorderAudioFormat.alac)
                Text("FLAC (lossless)").tag(RecorderAudioFormat.flac)
                Text(verbatim: "Opus").tag(RecorderAudioFormat.opus)
            }
            Picker("Quality", selection: $audioBitRate) {
                ForEach([128, 192, 256, 320], id: \.self) { Text(verbatim: "\($0) kbps").tag($0) }
            }
            .disabled(audioFormat.isLossless)
            Picker("Microphone", selection: $microphoneID) {
                Text("Automatic").tag("")
                ForEach(microphones) { Text(verbatim: $0.name).tag($0.id) }
                if !microphoneID.isEmpty, !microphones.contains(where: { $0.id == microphoneID }) { Text("Not connected").tag(microphoneID) }
            }
            Defaults.Toggle(key: .recorderMixesMicrophone) { Text("Mix the microphone with the Mac's sound") }
            Toggle("Cancel echo", isOn: $echoCancellation)
            if echoCancellation {
                Picker("Turn other sound down", selection: $ducking) {
                    Text("A little").tag(RecorderDucking.low)
                    Text("Medium").tag(RecorderDucking.medium)
                    Text("A lot").tag(RecorderDucking.high)
                }
            }
        } header: { Text("Sound") } footer: {
            Text("Automatic uses the Mac's own microphone when a Bluetooth headset is connected: opening the headset's microphone makes everything you hear in it dull. Unmixed, the microphone keeps a track of its own that can be balanced afterwards. Echo cancellation works with the system's default microphone.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var picture: some View {
        Section {
            Picker("Format", selection: $videoFormat) {
                Text(verbatim: "MP4").tag(RecorderVideoFormat.mp4)
                Text(verbatim: "MOV").tag(RecorderVideoFormat.mov)
            }
            .disabled(alpha)
            Picker("Encoder", selection: $videoCodec) {
                Text(verbatim: "H.264").tag(RecorderVideoCodec.h264)
                Text(verbatim: "H.265").tag(RecorderVideoCodec.hevc)
            }
            .disabled(alpha || hdr)
            Picker("Quality", selection: $videoQuality) {
                Text("Low").tag(RecorderVideoQuality.low)
                Text("Medium").tag(RecorderVideoQuality.medium)
                Text("High").tag(RecorderVideoQuality.high)
            }
            Picker("Frame rate", selection: $frameRate) {
                ForEach([10, 15, 24, 30, 60, 90, 120, 144, 240], id: \.self) { Text(verbatim: "\($0) fps").tag($0) }
            }
            Picker("Resolution", selection: $fullResolution) {
                Text("Full (Retina)").tag(true)
                Text("Normal (1×)").tag(false)
            }
            if CaptureEngine.supportsHDR {
                Toggle("Record HDR", isOn: $hdr).onChange(of: hdr) { if hdr { alpha = false } }
            }
            Toggle("Transparent background", isOn: $alpha).onChange(of: alpha) {
                if alpha { hdr = false; background = .clear } else if background == .clear { background = .wallpaper }
            }
            Picker("Background", selection: $background) {
                Text("Wallpaper").tag(RecorderBackground.wallpaper)
                if alpha { Text("Transparent").tag(RecorderBackground.clear) }
                Text("Black").tag(RecorderBackground.black)
                Text("White").tag(RecorderBackground.white)
                Text("Gray").tag(RecorderBackground.gray)
                Text("Yellow").tag(RecorderBackground.yellow)
                Text("Orange").tag(RecorderBackground.orange)
                Text("Green").tag(RecorderBackground.green)
                Text("Blue").tag(RecorderBackground.blue)
                Text("Red").tag(RecorderBackground.red)
                Text("Custom").tag(RecorderBackground.custom)
            }
            if background == .custom { ColorPicker("Color", selection: customColor, supportsOpacity: false) }
        } header: { Text("Picture") }
    }

    private var contents: some View {
        Section {
            Defaults.Toggle(key: .recorderCursor) { Text("Pointer") }
            Defaults.Toggle(key: .recorderPointerRing) { Text("Ring round the pointer") }
            Defaults.Toggle(key: .recorderMenuBar) { Text("Menu bar") }
            Defaults.Toggle(key: .recorderHidesControlCenter) { Text("Hide the clock, Wi-Fi and other system icons") }
            Defaults.Toggle(key: .recorderHidesDesktopFiles) { Text("Hide the files on the Desktop") }
            Defaults.Toggle(key: .recorderHidesCove) { Text("Hide Cove") }
        } header: { Text("In the Picture") }
    }

    private var behaviour: some View {
        Section {
            Picker("Countdown", selection: $countdown) {
                Text("None").tag(0)
                ForEach([3, 5, 10], id: \.self) { Text("\($0) seconds").tag($0) }
            }
            Defaults.Toggle(key: .recorderPreventsSleep) { Text("Keep the Mac awake") }
            Defaults.Toggle(key: .recorderShowsPreview) { Text("Show a preview afterwards") }
            Defaults.Toggle(key: .recorderTrimsAfterwards) { Text("Open the trimmer afterwards") }
            Stepper(value: $presenterDelay, in: 0...10) {
                LabeledContent("Hold the picture when Presenter Overlay changes") { Text("\(presenterDelay) seconds") }
            }
        } header: { Text("While Recording") }
    }

    private var blocked: some View {
        Section {
            ForEach(blockedApps, id: \.self) { id in
                HStack(spacing: 8) {
                    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                    if let url { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18) }
                    Text(verbatim: url.map { FileManager.default.displayName(atPath: $0.path) } ?? id)
                    Spacer()
                    Button { blockedApps.removeAll { $0 == id } } label: { Image(systemName: "minus.circle").frame(width: 18, height: 18) }
                        .buttonStyle(.borderless).foregroundStyle(.red).help(Text("Remove"))
                }
            }
            Button("Add App…", action: addApp)
        } header: { Text("Never in the Picture") } footer: {
            Text("These apps are left out when a screen or an area is recorded.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var customColor: Binding<Color> {
        Binding {
            customBackground.count == 3 ? Color(red: customBackground[0], green: customBackground[1], blue: customBackground[2]) : .black
        } set: { color in
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            customBackground = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for id in panel.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier }) where !blockedApps.contains(id) { blockedApps.append(id) }
    }
}
