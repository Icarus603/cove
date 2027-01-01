//
//  CaptureEngine.swift
//  boringNotch
//
//  One recording, from the first sample to the finished working file: the screen and the Mac's sound through ScreenCaptureKit, a
//  connected iPhone or iPad through AVFoundation, and the microphone. Everything is handled on one queue. The microphone is not
//  touched at all unless the recording asked for it.
//

import AVFoundation
import ScreenCaptureKit

final class CaptureEngine: NSObject, @unchecked Sendable {
    struct Levels: Sendable {
        var system = 0.0
        var microphone = 0.0
    }

    let target: CaptureTarget
    let options: RecorderOptions
    let plan: RecordingPlan
    let workingURL: URL

    /// The recording ended by itself: the display went away, macOS's own "Stop Sharing" was used, the disk is full.
    var onStop: (@Sendable (Error?) -> Void)?
    var onMicrophoneChange: (@Sendable (String?) -> Void)?
    /// Presenter Overlay came on (true) or went off; the camera is then macOS's.
    var onPresenter: (@Sendable (Bool) -> Void)?

    private let queue = DispatchQueue(label: "app.cove.recorder", qos: .userInitiated)
    private var writer: RecordingWriter?
    private var stream: SCStream?
    private var microphone: MicrophoneCapture?
    private var deviceSession: AVCaptureSession?
    private var levels = Levels()
    private var microphoneMuted = false
    private var holdFramesUntil = Date.distantPast
    private var ended = false
    private var overlays: [CGWindowID] = []

    init(target: CaptureTarget, options: RecorderOptions, folder: URL, name: String) {
        self.target = target
        self.options = options
        plan = RecordingPlan(source: target.source, options: options)
        workingURL = folder.appendingPathComponent(name).appendingPathExtension(plan.workingExtension)
        super.init()
    }

    // MARK: Start

    func start(overlays: [CGWindowID] = []) async throws {
        self.overlays = overlays
        do {
            if case .device(let id, let muted, let preset) = target {
                try startDevice(id, muted: muted, preset: preset)
            } else {
                try await startStream()
            }
        } catch {
            microphone?.stop()
            queue.sync { ended = true; writer?.cancel() }
            try? FileManager.default.removeItem(at: workingURL)
            throw error
        }
    }

    private func startStream() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let filter = try CaptureFilter(content: content, options: options, overlays: overlays).make(for: target)
        let source = target.source
        let configuration = Self.configuration(for: target, filter: filter, options: options)
        configuration.capturesAudio = !source.hasVideo || options.systemAudio
        configuration.sampleRate = 48_000
        configuration.channelCount = 2

        var video: RecordingWriter.Video?
        if source.hasVideo { video = videoSettings(width: configuration.width, height: configuration.height) }
        let writer = try RecordingWriter(url: workingURL, plan: plan, video: video, systemAudio: configuration.capturesAudio,
                                         microphone: options.usesMicrophone, options: options)
        queue.sync { self.writer = writer }
        try startMicrophone()

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if configuration.capturesAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        self.stream = stream
        try await stream.startCapture()
    }

    private func videoSettings(width: Int, height: Int) -> RecordingWriter.Video {
        let hdr = options.hdr && Self.supportsHDR, alpha = options.alpha && !hdr
        let codec = RecorderMath.codec(options.videoCodec, width: width, height: height, hdr: hdr, alpha: alpha)
        return .init(width: width, height: height, codec: codec,
                     bitRate: RecorderMath.videoBitRate(width: width, height: height, frameRate: options.frameRate, codec: codec, quality: options.videoQuality, hdr: hdr),
                     frameRate: options.frameRate, hdr: hdr, alpha: alpha)
    }

    static var supportsHDR: Bool { if #available(macOS 15, *) { true } else { false } }

    private static func configuration(for target: CaptureTarget, filter: SCContentFilter, options: RecorderOptions) -> SCStreamConfiguration {
        let configuration: SCStreamConfiguration
        if options.hdr, #available(macOS 15, *), target.source.hasVideo {
            configuration = SCStreamConfiguration(preset: .captureHDRStreamCanonicalDisplay)
            configuration.colorSpaceName = CGColorSpace.itur_2100_PQ
        } else {
            configuration = SCStreamConfiguration()
            configuration.pixelFormat = options.alpha ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            configuration.colorSpaceName = CGColorSpace.sRGB
            configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        }
        guard target.source.hasVideo else {
            // Only the sound is wanted; the picture is as small and as rare as it can be.
            configuration.width = 2
            configuration.height = 2
            configuration.minimumFrameInterval = CMTime(value: 10, timescale: 1)
            configuration.showsCursor = false
            return configuration
        }
        var points = filter.contentRect.size
        if case .area(_, let rect) = target {
            configuration.sourceRect = rect
            points = rect.size
        }
        let size = RecorderMath.pixelSize(points: points, scale: Double(filter.pointPixelScale), fullResolution: options.fullResolution)
        configuration.width = size.width
        configuration.height = size.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.frameRate))
        configuration.queueDepth = 8
        configuration.showsCursor = options.showsCursor
        if options.background != .wallpaper || options.alpha { configuration.backgroundColor = options.backgroundColor }
        return configuration
    }

    private func startMicrophone() throws {
        guard options.usesMicrophone else { return }
        let capture = MicrophoneCapture(queue: queue) { [weak self] sample in
            guard let self, !self.ended else { return }
            if self.microphoneMuted {
                // Silence keeps the track running, so that what is said afterwards stays in step with the rest.
                let length = CMTime(value: CMTimeValue(sample.numSamples), timescale: 48_000)
                sample.silence(from: sample.presentationTimeStamp, lasting: length).forEach { self.writer?.microphone($0) }
                return
            }
            self.levels.microphone = max(self.levels.microphone, sample.level)
            self.writer?.microphone(sample)
        }
        capture.onDeviceChange = { [weak self] name in self?.onMicrophoneChange?(name) }
        microphone = capture
        try capture.start(options.microphone, echoCancellation: options.echoCancellation, ducking: options.ducking)
    }

    // MARK: iPhone and iPad

    private func startDevice(_ id: String, muted: Bool, preset: CaptureTarget.DevicePreset) throws {
        guard let device = AVCaptureDevice(uniqueID: id) else { throw CaptureFilter.Failure.gone }
        let session = AVCaptureSession()
        session.sessionPreset = switch preset { case .low: .low; case .medium: .medium; case .high: .high }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CaptureFilter.Failure.gone }
        session.addInput(input)
        let picture = AVCaptureVideoDataOutput()
        picture.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        picture.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(picture) else { throw CaptureFilter.Failure.gone }
        session.addOutput(picture)
        if !muted {
            let sound = AVCaptureAudioDataOutput()
            sound.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ]
            sound.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(sound) { session.addOutput(sound) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(deviceLeft(_:)), name: AVCaptureDevice.wasDisconnectedNotification, object: device)
        deviceSession = session
        try startMicrophone()
        session.startRunning()
    }

    var previewSession: AVCaptureSession? { deviceSession }

    @objc private func deviceLeft(_ note: Notification) { endedByItself(nil) }

    /// The phone's picture has a size only once it arrives.
    private func deviceFrame(_ sample: CMSampleBuffer) {
        if writer == nil, let image = sample.imageBuffer {
            let width = RecorderMath.even(Double(CVPixelBufferGetWidth(image))), height = RecorderMath.even(Double(CVPixelBufferGetHeight(image)))
            guard case .device(_, let muted, _) = target else { return }
            do {
                var video = videoSettings(width: width, height: height)
                video.hdr = false
                video.alpha = false
                writer = try RecordingWriter(url: workingURL, plan: plan, video: video, systemAudio: !muted,
                                             microphone: options.usesMicrophone, options: options)
            } catch { return endedByItself(error) }
        }
        writer?.video(sample)
    }

    // MARK: Control

    /// Seconds recorded and the loudness since the last call.
    func reading() -> (elapsed: TimeInterval, levels: Levels) {
        queue.sync {
            defer { levels = Levels() }
            return (writer?.elapsed ?? 0, levels)
        }
    }

    func setPaused(_ paused: Bool) { queue.sync { paused ? writer?.pause() : writer?.resume() } }
    func setMicrophoneMuted(_ muted: Bool) { queue.sync { microphoneMuted = muted } }

    /// Cove's camera, ring or magnifier appeared or went away.
    func setOverlays(_ ids: [CGWindowID]) async {
        guard ids != overlays, let stream else { return }
        overlays = ids
        guard target.source.showsOverlays || target.isSeveralWindows,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              ids == overlays,   // another change came while this one was looked up
              let filter = try? CaptureFilter(content: content, options: options, overlays: ids).make(for: target) else { return }
        try? await stream.updateContentFilter(filter)
    }

    func currentFrame() -> CVPixelBuffer? { queue.sync { writer?.currentFrame() } }

    private func endedByItself(_ error: Error?) {
        queue.async { [self] in
            guard !ended else { return }
            ended = true
            onStop?(error)
        }
    }

    /// Stops and closes the working file. The file does not wait for macOS to let go of the screen: its answer can fail to come.
    func stop() async throws {
        let writer = queue.sync { () -> RecordingWriter? in
            ended = true
            return self.writer
        }
        microphone?.stop()
        deviceSession?.stopRunning()
        NotificationCenter.default.removeObserver(self)
        if let stream { Task.detached { try? await stream.stopCapture() } }
        stream = nil
        guard let writer else { throw RecordingWriter.Failure.nothingRecorded }
        try await writer.finish()
    }
}

extension CaptureTarget {
    var isSeveralWindows: Bool { if case .windows(let ids, _) = self { ids.count > 1 } else { false } }
}

extension CaptureEngine: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !ended, sample.isValid, let writer else { return }
        switch type {
        case .screen:
            guard target.source.hasVideo, Date() >= holdFramesUntil,
                  let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  let status = info[.status] as? Int, SCFrameStatus(rawValue: status) == .complete else { return }
            writer.video(sample)
        case .audio:
            levels.system = max(levels.system, sample.level)
            writer.systemAudio(sample)
        default: break
        }
        if let error = writer.error { endedByItself(error) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let byUser = (error as? SCStreamError)?.code == .userStopped
        endedByItself(byUser ? nil : error)
    }

    // The picture is held back until macOS has cut the presenter out of the room behind them.
    func outputVideoEffectDidStart(for stream: SCStream) { presenter(true) }
    func outputVideoEffectDidStop(for stream: SCStream) { presenter(false) }

    private func presenter(_ on: Bool) {
        queue.async { [self] in if on { holdFramesUntil = Date().addingTimeInterval(options.presenterDelay) } }
        onPresenter?(on)
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !ended, let clock = deviceSession?.synchronizationClock,
              let sample = sample.moved(to: clock.convertTime(sample.presentationTimeStamp, to: CMClock.hostTimeClock)) else { return }
        if output is AVCaptureVideoDataOutput {
            deviceFrame(sample)
        } else {
            levels.system = max(levels.system, sample.level)
            writer?.systemAudio(sample)
        }
        if let error = writer?.error { endedByItself(error) }
    }
}
