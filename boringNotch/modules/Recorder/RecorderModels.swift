//
//  RecorderModels.swift
//  boringNotch
//
//  The recorder's choices and its arithmetic: what can be recorded, the formats, which file is written while recording and what is
//  made of it afterwards, bit rates, sizes and the clock that leaves pauses out. Foundation and CoreMedia only, so
//  scripts/test-recorder.sh can compile it alone.
//

import CoreMedia
import Foundation

enum RecordingSource: String, CaseIterable, Codable, Sendable {
    case systemAudio, screen, area, application, window, device

    var hasVideo: Bool { self != .systemAudio }
    /// Cove's own overlays (camera, pointer ring, magnifier) are part of the picture; a single window is filmed without anything over it.
    var showsOverlays: Bool { self == .screen || self == .area || self == .application }
}

enum RecorderAudioFormat: String, CaseIterable, Codable, Sendable {
    case aac, mp3, alac, flac, opus

    var isLossless: Bool { self == .alac || self == .flac }
    var fileExtension: String {
        switch self {
        case .aac, .alac: return "m4a"
        case .mp3: return "mp3"
        case .flac: return "flac"
        case .opus: return "caf"
        }
    }
    /// A film's sound track is AAC or Apple Lossless; the other formats stand for the nearest of the two.
    var inVideo: RecorderAudioFormat { isLossless ? .alac : .aac }
}

enum RecorderVideoFormat: String, CaseIterable, Codable, Sendable { case mp4, mov }
enum RecorderVideoCodec: String, CaseIterable, Codable, Sendable { case h264, hevc }
enum RecorderVideoQuality: String, CaseIterable, Codable, Sendable { case low, medium, high }
enum RecorderDucking: String, CaseIterable, Codable, Sendable { case low, medium, high }
enum RecorderBackground: String, CaseIterable, Codable, Sendable {
    case wallpaper, clear, black, white, gray, yellow, orange, green, blue, red, custom
}

enum MicrophoneChoice: Equatable, Sendable {
    case off
    /// The system's own input, except a Bluetooth headset's: see `MicrophoneRules.automatic`.
    case automatic
    case device(String)
}

/// Everything a recording needs to know, fixed when it starts.
struct RecorderOptions: Sendable {
    var microphone: MicrophoneChoice = .off
    var systemAudio = true
    /// The microphone goes into the same track as the Mac's sound; otherwise it keeps a track of its own.
    var mixesMicrophone = true
    var echoCancellation = false
    var ducking: RecorderDucking = .medium

    var audioFormat: RecorderAudioFormat = .aac
    /// kbit/s; ignored by the lossless formats.
    var audioBitRate = 256

    var videoFormat: RecorderVideoFormat = .mp4
    var videoCodec: RecorderVideoCodec = .hevc
    var videoQuality: RecorderVideoQuality = .high
    var frameRate = 60
    var fullResolution = true
    var hdr = false
    var alpha = false
    var background: RecorderBackground = .wallpaper
    var customBackground: [Double] = [0, 0, 0]

    var showsCursor = true
    var includesMenuBar = true
    var hidesDesktopFiles = false
    var hidesControlCenter = false
    var hidesCove = true
    var blockedApps: [String] = []
    var presenterDelay: TimeInterval = 1

    var usesMicrophone: Bool { microphone != .off }
}

/// Which file is written while recording, and what is made of it when it stops. What is recorded always goes into a movie file that
/// is brought up to date every few seconds, so a crash loses seconds and not the meeting.
struct RecordingPlan: Equatable, Codable, Sendable {
    enum Finish: String, Codable, Sendable {
        /// The file is what was asked for already.
        case keep
        /// Same sound, other wrapper: the samples are copied.
        case rewrap
        /// The sound is decoded and written in the chosen format; the picture, if any, is copied.
        case convert
    }

    var workingExtension: String
    var workingAudio: RecorderAudioFormat
    var finalExtension: String
    var finalAudio: RecorderAudioFormat
    var finish: Finish
    /// The system's sound and the microphone end up in one track.
    var mixes: Bool

    init(source: RecordingSource, options: RecorderOptions) {
        let hasSystemTrack = !source.hasVideo || options.systemAudio
        mixes = options.usesMicrophone && hasSystemTrack && options.mixesMicrophone
        if source.hasVideo {
            finalExtension = options.alpha ? RecorderVideoFormat.mov.rawValue : options.videoFormat.rawValue
            finalAudio = options.audioFormat.inVideo
            finish = mixes ? .convert : .keep
            workingExtension = mixes ? "mov" : finalExtension
            workingAudio = mixes ? .alac : finalAudio
        } else {
            // Two tracks only fit in an MPEG-4 or QuickTime file.
            let separate = options.usesMicrophone && !mixes
            finalAudio = separate ? options.audioFormat.inVideo : options.audioFormat
            finalExtension = finalAudio.fileExtension
            workingExtension = "mov"
            let direct = !mixes && (finalAudio == .aac || finalAudio == .alac)
            workingAudio = direct ? finalAudio : .alac
            finish = direct ? .rewrap : .convert
        }
    }
}

enum RecorderMath {
    /// Encoders take even sizes only.
    static func even(_ value: Double) -> Int { max(2, Int(value.rounded(.down)) / 2 * 2) }

    static func pixelSize(points: CGSize, scale: Double, fullResolution: Bool) -> (width: Int, height: Int) {
        let factor = fullResolution ? max(scale, 1) : 1
        return (even(points.width * factor), even(points.height * factor))
    }

    /// Apple's H.264 encoder stops at 4096 pixels a side; HDR and transparency exist in HEVC only.
    static func codec(_ wanted: RecorderVideoCodec, width: Int, height: Int, hdr: Bool, alpha: Bool) -> RecorderVideoCodec {
        hdr || alpha || max(width, height) > 4096 ? .hevc : wanted
    }

    /// Bits per second for a screen recording: so many bits for each pixel of each frame, growing more slowly than the frame rate,
    /// since at a high rate most of a frame repeats the one before.
    static func videoBitRate(width: Int, height: Int, frameRate: Int, codec: RecorderVideoCodec, quality: RecorderVideoQuality, hdr: Bool) -> Int {
        let bitsPerPixel: Double = switch quality { case .low: 0.035; case .medium: 0.08; case .high: 0.16 }
        let frames = 30 * pow(Double(max(frameRate, 1)) / 30, 0.7)
        var rate = Double(width * height) * frames * bitsPerPixel
        if codec == .hevc { rate *= 0.6 }
        if hdr { rate *= 1.5 }
        return min(max(Int(rate), 400_000), 160_000_000)
    }

    /// AAC takes no more than 160 kbit/s for one channel.
    static func audioBitRate(_ kilobits: Int, channels: Int) -> Int { min(kilobits, channels == 1 ? 160 : 320) * 1000 }

    /// "0:07", "12:34", "1:02:03".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// A rectangle drawn on a screen (AppKit: global, from the bottom left) in that display's own space (from its top left), on whole
    /// points and inside the display.
    static func areaOnDisplay(_ rect: CGRect, screenFrame: CGRect) -> CGRect {
        let inside = rect.intersection(screenFrame)
        guard !inside.isNull else { return .zero }
        return CGRect(x: inside.minX - screenFrame.minX, y: screenFrame.maxY - inside.maxY, width: inside.width, height: inside.height).integral
            .intersection(CGRect(origin: .zero, size: screenFrame.size))
    }

    /// Loudness between 0 and 1 for a meter: -60 dB and below is silent, 0 dB is full.
    static func level(rms: Double) -> Double {
        guard rms > 0 else { return 0 }
        return min(max((20 * log10(rms) + 60) / 60, 0), 1)
    }

    /// `name`, or `name 2`, `name 3`, … when it is taken.
    static func freeName(_ name: String, extension ext: String, taken: (String) -> Bool) -> String {
        var candidate = "\(name).\(ext)", index = 2
        while taken(candidate) { candidate = "\(name) \(index).\(ext)"; index += 1 }
        return candidate
    }

    static func timestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: date)
    }
}

/// Which inputs are real microphones, and which one to use when the user has not named one.
enum MicrophoneRules {
    enum Kind: Sendable { case builtIn, bluetooth, virtual, other }

    /// From Core Audio's transport codes: 'bltn', 'blue' and 'blea', 'virt' and 'grup'.
    static func kind(transport: UInt32) -> Kind {
        switch transport {
        case 0x626C_746E: return .builtIn
        case 0x626C_7565, 0x626C_6561: return .bluetooth
        case 0x7669_7274, 0x6772_7570: return .virtual
        default: return .other
        }
    }

    static func isHidden(name: String) -> Bool { name.contains("CADefaultDeviceAggregate") }

    /// Opening a Bluetooth headset's microphone switches the headset to its call mode, and everything heard in it turns dull. A
    /// meeting app's virtual device carries no voice of its own. In both cases the Mac's built-in microphone is used, if there is one.
    static func automatic<ID: Equatable>(default current: ID?, from devices: [(id: ID, kind: Kind)]) -> ID? {
        let chosen = devices.first { $0.id == current }
        if let chosen, chosen.kind != .bluetooth, chosen.kind != .virtual { return chosen.id }
        return (devices.first { $0.kind == .builtIn } ?? devices.first { $0.kind == .other } ?? chosen ?? devices.first)?.id
    }
}

/// Turns the host clock into recording time: pauses are cut out, and what was captured during one is dropped.
struct RecordingClock: Sendable {
    private(set) var start: CMTime?
    private var pauses: [(from: CMTime, to: CMTime?)] = []

    var isPaused: Bool { pauses.last.map { $0.to == nil } ?? false }

    mutating func begin(at time: CMTime) { if start == nil { start = time } }

    mutating func pause(at time: CMTime) {
        guard !isPaused else { return }
        pauses.append((time, nil))
    }

    mutating func resume(at time: CMTime) {
        guard isPaused, let from = pauses.last?.from else { return }
        pauses[pauses.count - 1].to = CMTimeMaximum(time, from)
    }

    /// Where a sample taken at `time` belongs in the file, or nil when it was taken before the start or during a pause.
    func map(_ time: CMTime) -> CMTime? {
        guard let start, time >= start else { return nil }
        var cut = CMTime.zero
        for pause in pauses {
            guard time >= pause.from else { break }
            guard let to = pause.to, time >= to else { return nil }
            cut = cut + (to - pause.from)
        }
        return time - cut
    }

    /// Seconds recorded at `time`, standing still during a pause.
    func elapsed(at time: CMTime) -> TimeInterval {
        guard let start, time > start else { return 0 }
        var total = time - start
        for pause in pauses where pause.from < time {
            total = total - (CMTimeMinimum(pause.to ?? time, time) - CMTimeMaximum(pause.from, start))
        }
        return max(total.seconds, 0)
    }
}
