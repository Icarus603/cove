//
//  RecorderDefaults.swift
//  boringNotch
//
//  The recorder's settings, and the options a recording starts with, read from them.
//

import Defaults
import KeyboardShortcuts
import SwiftUI

extension RecorderAudioFormat: Defaults.Serializable {}
extension RecorderVideoFormat: Defaults.Serializable {}
extension RecorderVideoCodec: Defaults.Serializable {}
extension RecorderVideoQuality: Defaults.Serializable {}
extension RecorderDucking: Defaults.Serializable {}
extension RecorderBackground: Defaults.Serializable {}
extension CaptureTarget.DevicePreset: Defaults.Serializable {}

extension Defaults.Keys {
    // MARK: Recorder
    // No dots in these names: a name with one cannot be observed, and the switches that show it would not move.
    static let recorderMicrophone = Key<Bool>("recorderMicrophone", default: false)
    /// Empty: chosen automatically.
    static let recorderMicrophoneID = Key<String>("recorderMicrophoneID", default: "")
    static let recorderMixesMicrophone = Key<Bool>("recorderMixesMicrophone", default: true)
    static let recorderEchoCancellation = Key<Bool>("recorderEchoCancellation", default: false)
    static let recorderDucking = Key<RecorderDucking>("recorderDucking", default: .medium)
    static let recorderAudioFormat = Key<RecorderAudioFormat>("recorderAudioFormat", default: .aac)
    static let recorderAudioBitRate = Key<Int>("recorderAudioBitRate", default: 256)

    static let recorderVideoFormat = Key<RecorderVideoFormat>("recorderVideoFormat", default: .mp4)
    static let recorderVideoCodec = Key<RecorderVideoCodec>("recorderVideoCodec", default: .hevc)
    static let recorderVideoQuality = Key<RecorderVideoQuality>("recorderVideoQuality", default: .high)
    static let recorderFrameRate = Key<Int>("recorderFrameRate", default: 60)
    static let recorderFullResolution = Key<Bool>("recorderFullResolution", default: true)
    static let recorderHDR = Key<Bool>("recorderHdr", default: false)
    static let recorderAlpha = Key<Bool>("recorderAlpha", default: false)
    static let recorderBackground = Key<RecorderBackground>("recorderBackground", default: .wallpaper)
    static let recorderCustomBackground = Key<[Double]>("recorderCustomBackground", default: [0.12, 0.12, 0.14])

    static let recorderSystemAudio = Key<Bool>("recorderSystemAudio", default: true)
    static let recorderCursor = Key<Bool>("recorderCursor", default: true)
    static let recorderPointerRing = Key<Bool>("recorderPointerRing", default: false)
    static let recorderMenuBar = Key<Bool>("recorderMenuBar", default: true)
    static let recorderHidesDesktopFiles = Key<Bool>("recorderHidesDesktopFiles", default: false)
    static let recorderHidesControlCenter = Key<Bool>("recorderHidesControlCenter", default: false)
    static let recorderHidesCove = Key<Bool>("recorderHidesCove", default: true)
    static let recorderBlockedApps = Key<[String]>("recorderBlockedApps", default: [])

    static let recorderCountdown = Key<Int>("recorderCountdown", default: 0)
    static let recorderPresenterDelay = Key<Int>("recorderPresenterDelay", default: 1)
    static let recorderPreventsSleep = Key<Bool>("recorderPreventsSleep", default: true)
    static let recorderShowsPreview = Key<Bool>("recorderShowsPreview", default: true)
    static let recorderTrimsAfterwards = Key<Bool>("recorderTrimsAfterwards", default: false)
    /// Minutes after which a recording stops by itself; 0 is never.
    static let recorderAutoStop = Key<Int>("recorderAutoStop", default: 0)
    /// Empty: Cove's own folder, and so the shelf.
    static let recorderFolder = Key<String>("recorderFolder", default: "")

    static let recorderDevicePreset = Key<CaptureTarget.DevicePreset>("recorderDevicePreset", default: .high)
    static let recorderDeviceMuted = Key<Bool>("recorderDeviceMuted", default: false)
    /// The last area drawn on each display (by its UUID): x, y, width, height from its bottom left.
    static let recorderAreas = Key<[String: [Double]]>("recorderAreas", default: [:])
}

extension RecorderOptions {
    /// As set in Settings and in the notch.
    @MainActor
    static var current: RecorderOptions {
        var options = RecorderOptions()
        if Defaults[.recorderMicrophone] {
            options.microphone = Defaults[.recorderMicrophoneID].isEmpty ? .automatic : .device(Defaults[.recorderMicrophoneID])
        }
        options.systemAudio = Defaults[.recorderSystemAudio]
        options.mixesMicrophone = Defaults[.recorderMixesMicrophone]
        options.echoCancellation = Defaults[.recorderEchoCancellation]
        options.ducking = Defaults[.recorderDucking]
        options.audioFormat = Defaults[.recorderAudioFormat]
        options.audioBitRate = Defaults[.recorderAudioBitRate]
        options.videoFormat = Defaults[.recorderVideoFormat]
        options.videoCodec = Defaults[.recorderVideoCodec]
        options.videoQuality = Defaults[.recorderVideoQuality]
        options.frameRate = Defaults[.recorderFrameRate]
        options.fullResolution = Defaults[.recorderFullResolution]
        options.hdr = Defaults[.recorderHDR]
        options.alpha = Defaults[.recorderAlpha] && !options.hdr
        options.background = Defaults[.recorderBackground]
        if options.background == .clear, !options.alpha { options.background = .wallpaper }
        options.customBackground = Defaults[.recorderCustomBackground]
        options.showsCursor = Defaults[.recorderCursor]
        options.includesMenuBar = Defaults[.recorderMenuBar]
        options.hidesDesktopFiles = Defaults[.recorderHidesDesktopFiles]
        options.hidesControlCenter = Defaults[.recorderHidesControlCenter]
        options.hidesCove = Defaults[.recorderHidesCove]
        options.blockedApps = Defaults[.recorderBlockedApps]
        options.presenterDelay = TimeInterval(Defaults[.recorderPresenterDelay])
        return options
    }
}

extension KeyboardShortcuts.Name {
    static let recorderOpen = Self("recorderOpen")
    static let recorderStop = Self("recorderStop")
    static let recorderPause = Self("recorderPause")
    static let recorderSystemAudio = Self("recorderSystemAudio")
    static let recorderScreen = Self("recorderScreen")
    static let recorderWindow = Self("recorderWindow")
    static let recorderArea = Self("recorderArea")
    static let recorderSaveFrame = Self("recorderSaveFrame")
    static let recorderMagnifier = Self("recorderMagnifier")
}

/// How each kind of recording looks: its symbol, its name and its colour from the Song palette the System cards use.
extension RecordingSource {
    var symbol: String {
        switch self {
        case .systemAudio: return "waveform"
        case .screen: return "display"
        case .area: return "rectangle.dashed"
        case .application: return "app.dashed"
        case .window: return "macwindow"
        case .device: return "iphone"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .systemAudio: return "System Audio"
        case .screen: return "Screen"
        case .area: return "Area"
        case .application: return "App"
        case .window: return "Window"
        case .device: return "iPhone, iPad"
        }
    }

    var hue: SystemHue {
        switch self {
        case .systemAudio: return .cpu
        case .screen: return .disk
        case .area: return .gpu
        case .application: return .power
        case .window: return .network
        case .device: return .memory
        }
    }
}
