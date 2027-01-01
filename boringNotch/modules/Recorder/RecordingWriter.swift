//
//  RecordingWriter.swift
//  boringNotch
//
//  Writes a recording's samples into its working file. Every sample arrives stamped with the host clock; the recording clock drops
//  what was captured during a pause and closes the gap. All calls come from the recording's own queue.
//

import AVFoundation
import CoreImage
import VideoToolbox

final class RecordingWriter: @unchecked Sendable {
    struct Video {
        var width: Int
        var height: Int
        var codec: RecorderVideoCodec
        var bitRate: Int
        var frameRate: Int
        var hdr = false
        var alpha = false
    }

    enum Failure: LocalizedError {
        case unsupported, nothingRecorded
        var errorDescription: String? {
            switch self {
            case .unsupported: return String(localized: "This combination of formats cannot be recorded.")
            case .nothingRecorded: return String(localized: "Nothing was recorded.")
            }
        }
    }

    /// One sound track. Sound is never dropped: what the writer cannot take yet waits here.
    private final class SoundTrack {
        let input: AVAssetWriterInput
        var waiting: [CMSampleBuffer] = []
        /// Where the sound so far ends. AVAssetWriter joins sounds end to end whatever their times say, so a hole is filled with
        /// silence; otherwise all that follows it would be heard too early.
        private var end: CMTime?
        private static let tolerance = CMTime(value: 30, timescale: 1000)
        init(_ input: AVAssetWriterInput) { self.input = input }

        func append(_ sample: CMSampleBuffer, sessionStart: CMTime) {
            // Counted by what was written, not by the last sound's time: holes too small to fill add up until they are not.
            var reached = end ?? sessionStart
            let hole = sample.presentationTimeStamp - reached
            if hole > Self.tolerance {
                waiting += sample.silence(from: reached, lasting: hole)
                reached = sample.presentationTimeStamp
            }
            waiting.append(sample)
            end = reached + CMTime(value: CMTimeValue(sample.numSamples), timescale: 48_000)
            flush()
        }

        func flush() {
            while !waiting.isEmpty, input.isReadyForMoreMediaData {
                if !input.append(waiting.removeFirst()) { return }
            }
        }
    }

    private let writer: AVAssetWriter
    private var videoInput: AVAssetWriterInput?
    private var systemTrack: SoundTrack?
    private var microphoneTrack: SoundTrack?
    private(set) var clock = RecordingClock()
    private var lastFrame: CMSampleBuffer?
    private var lastFrameTime = CMTime.invalid

    init(url: URL, plan: RecordingPlan, video: Video?, systemAudio: Bool, microphone: Bool, options: RecorderOptions) throws {
        let type: AVFileType = plan.workingExtension == "mp4" ? .mp4 : .mov
        writer = try AVAssetWriter(outputURL: url, fileType: type)
        writer.movieFragmentInterval = CMTime(value: 5, timescale: 1)
        if let video {
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(video))
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw Failure.unsupported }
            writer.add(input)
            videoInput = input
        }
        func sound(channels: Int) throws -> SoundTrack {
            let settings = Self.audioSettings(plan.workingAudio, bitRate: options.audioBitRate, channels: channels)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw Failure.unsupported }
            writer.add(input)
            return SoundTrack(input)
        }
        if systemAudio { systemTrack = try sound(channels: 2) }
        if microphone { microphoneTrack = try sound(channels: 1) }
        guard writer.startWriting() else { throw writer.error ?? Failure.unsupported }
    }

    static func audioSettings(_ format: RecorderAudioFormat, bitRate: Int, channels: Int) -> [String: Any] {
        var settings: [String: Any] = [AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels]
        if format.isLossless {
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = 24
        } else {
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = RecorderMath.audioBitRate(bitRate, channels: channels)
        }
        return settings
    }

    private static func videoSettings(_ video: Video) -> [String: Any] {
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: video.bitRate,
            AVVideoExpectedSourceFrameRateKey: video.frameRate,
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
        ]
        let codec: AVVideoCodecType
        switch video.codec {
        case .h264:
            codec = .h264
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        case .hevc:
            codec = video.alpha ? .hevcWithAlpha : .hevc
            if !video.alpha {
                compression[AVVideoProfileLevelKey] = (video.hdr ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String
            }
        }
        return [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: video.width,
            AVVideoHeightKey: video.height,
            // A turned phone or a window made smaller keeps its shape inside the same picture.
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: video.hdr
                ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                   AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
                : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                   AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ]
    }

    // MARK: Samples

    var error: Error? { writer.status == .failed ? writer.error : nil }
    var hasStarted: Bool { clock.start != nil }

    private func begin(at time: CMTime) {
        guard clock.start == nil else { return }
        clock.begin(at: time)
        writer.startSession(atSourceTime: time)
    }

    /// `sample` moved to its place in the file, or nil when it does not belong there.
    private func placed(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard writer.status == .writing, let time = clock.map(sample.presentationTimeStamp) else { return nil }
        return time == sample.presentationTimeStamp ? sample : sample.moved(to: time)
    }

    /// A recording with a picture starts with its first frame.
    func video(_ sample: CMSampleBuffer) {
        guard let videoInput else { return }
        begin(at: sample.presentationTimeStamp)
        guard let placed = placed(sample) else { return }
        let time = placed.presentationTimeStamp
        guard !lastFrameTime.isValid || time > lastFrameTime, videoInput.isReadyForMoreMediaData else { return }
        lastFrame = placed
        lastFrameTime = time
        videoInput.append(placed)
    }

    func systemAudio(_ sample: CMSampleBuffer) {
        if videoInput == nil { begin(at: sample.presentationTimeStamp) }
        guard let systemTrack, let placed = placed(sample), let start = clock.start else { return }
        systemTrack.append(placed, sessionStart: start)
    }

    func microphone(_ sample: CMSampleBuffer) {
        if videoInput == nil, systemTrack == nil { begin(at: sample.presentationTimeStamp) }
        guard let microphoneTrack, let placed = placed(sample), let start = clock.start else { return }
        microphoneTrack.append(placed, sessionStart: start)
    }

    // MARK: Control

    private static var now: CMTime { CMClock.hostTimeClock.time }
    var isPaused: Bool { clock.isPaused }
    var elapsed: TimeInterval { clock.elapsed(at: Self.now) }
    func pause() { clock.pause(at: Self.now) }
    func resume() { clock.resume(at: Self.now) }

    /// The picture on screen now.
    func currentFrame() -> CVPixelBuffer? { lastFrame?.imageBuffer }

    func finish() async throws {
        guard writer.status == .writing else { throw writer.error ?? Failure.nothingRecorded }
        guard let start = clock.start else {
            writer.cancelWriting()
            throw Failure.nothingRecorded
        }
        let end = start + CMTime(seconds: elapsed, preferredTimescale: 48_000)
        // The screen sends a frame only when something changes; the last one stands until the end.
        let close = end - CMTime(value: 1, timescale: 60)
        if let videoInput, let lastFrame, close > lastFrameTime, videoInput.isReadyForMoreMediaData, let copy = lastFrame.moved(to: close) {
            videoInput.append(copy)
        }
        for track in [systemTrack, microphoneTrack].compactMap({ $0 }) {
            for _ in 0..<200 where !track.waiting.isEmpty {
                track.flush()
                if !track.waiting.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
            }
            track.input.markAsFinished()
        }
        videoInput?.markAsFinished()
        lastFrame = nil
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? Failure.nothingRecorded }
    }

    func cancel() { if writer.status == .writing { writer.cancelWriting() } }
}

extension CMSampleBuffer {
    /// The same samples at another time; the spacing inside the buffer is kept.
    func moved(to time: CMTime) -> CMSampleBuffer? {
        guard var timings = try? sampleTimingInfos(), !timings.isEmpty else { return nil }
        let shift = time - presentationTimeStamp
        for index in timings.indices {
            timings[index].presentationTimeStamp = timings[index].presentationTimeStamp + shift
            if timings[index].decodeTimeStamp.isValid { timings[index].decodeTimeStamp = timings[index].decodeTimeStamp + shift }
        }
        return try? CMSampleBuffer(copying: self, withNewTiming: timings)
    }

    /// Silence in this sound's format, in pieces of at most a second that share one block of zeros.
    func silence(from start: CMTime, lasting length: CMTime) -> [CMSampleBuffer] {
        guard let formatDescription, let format = formatDescription.audioStreamBasicDescription, format.mSampleRate > 0 else { return [] }
        let rate = Int(format.mSampleRate)
        let planes = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? Int(format.mChannelsPerFrame) : 1
        let frameBytes = Int(format.mBytesPerFrame) * planes
        var left = Int((length.seconds * format.mSampleRate).rounded()), time = start
        var block: CMBlockBuffer?
        let bytes = min(left, rate) * frameBytes
        guard bytes > 0, CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                            offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block, CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr else { return [] }
        var pieces: [CMSampleBuffer] = []
        while left > 0 {
            let frames = min(left, rate)
            var part: CMBlockBuffer?, piece: CMSampleBuffer?
            guard CMBlockBufferCreateWithBufferReference(allocator: nil, referenceBuffer: block, offsetToData: 0, dataLength: frames * frameBytes, flags: 0, blockBufferOut: &part) == noErr, let part,
                  CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: part, formatDescription: formatDescription, sampleCount: frames,
                                                                       presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &piece) == noErr, let piece else { break }
            pieces.append(piece)
            left -= frames
            time = time + CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(rate))
        }
        return pieces
    }

    /// Loudness of 32-bit float sound, 0 to 1.
    var level: Double {
        var sum = 0.0, count = 0
        try? withAudioBufferList { list, _ in
            for buffer in list {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let samples = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                for index in stride(from: 0, to: samples, by: 4) {
                    sum += Double(data[index] * data[index])
                    count += 1
                }
            }
        }
        return count > 0 ? RecorderMath.level(rms: (sum / Double(count)).squareRoot()) : 0
    }
}
