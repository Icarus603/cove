//
//  RecordingFinisher.swift
//  boringNotch
//
//  Makes the finished file: the working file moved, rewrapped, or its sound mixed and converted. Trimming and balancing a finished
//  recording go the same way.
//

import AVFoundation
import LAME

enum RecordingFinisher {
    enum Failure: LocalizedError {
        case unreadable, unsupported
        var errorDescription: String? {
            switch self {
            case .unreadable: return String(localized: "The recording could not be read.")
            case .unsupported: return String(localized: "The recording could not be saved in this format.")
            }
        }
    }

    /// `volumes`: one for each sound track, in order; missing ones are 1.
    struct Edit: Sendable {
        var range: CMTimeRange?
        var volumes: [Float] = []
        var changesSound: Bool { volumes.contains { abs($0 - 1) > 0.005 } }
    }

    static func finish(_ working: URL, plan: RecordingPlan, bitRate: Int, to final: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        switch plan.finish {
        case .keep: try FileManager.default.moveItem(at: working, to: final)
        case .rewrap: try await copy(working, to: final, range: nil)
        case .convert: try await convert(working, to: final, format: plan.finalAudio, bitRate: bitRate, edit: Edit(), progress: progress)
        }
    }

    /// A changed copy of a finished recording, in the format it has.
    static func edited(_ source: URL, edit: Edit, bitRate: Int, to final: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let format = await soundFormat(of: source)
        let film = ["mp4", "mov"].contains(final.pathExtension)
        if !edit.changesSound, film || final.pathExtension == "m4a" {
            try await copy(source, to: final, range: edit.range)
        } else if film, edit.range != nil {
            // A copied picture can only be cut at the end of the line, once the sound has been balanced over its whole length.
            let whole = final.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(final.pathExtension)")
            defer { try? FileManager.default.removeItem(at: whole) }
            try await convert(source, to: whole, format: format, bitRate: bitRate, edit: Edit(range: nil, volumes: edit.volumes), progress: progress)
            try await copy(whole, to: final, range: edit.range)
        } else {
            try await convert(source, to: final, format: format, bitRate: bitRate, edit: edit, progress: progress)
        }
    }

    private static func soundFormat(of url: URL) async -> RecorderAudioFormat {
        switch url.pathExtension.lowercased() {
        case "mp3": return .mp3
        case "flac": return .flac
        case "caf": return .opus
        default:
            let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first
            let codec = try? await track?.load(.formatDescriptions).first?.mediaSubType
            return codec == .appleLossless ? .alac : .aac
        }
    }

    // MARK: Copying

    private static func copy(_ source: URL, to final: URL, range: CMTimeRange?) async throws {
        let asset = AVURLAsset(url: source)
        if final.pathExtension == "m4a", case let sounds = try await asset.loadTracks(withMediaType: .audio), sounds.count > 1 {
            // The export session writes a single track into an M4A.
            return try await copyTracks(sounds, of: asset, to: final, range: range)
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw Failure.unreadable }
        session.outputURL = final
        session.outputFileType = switch final.pathExtension { case "m4a": .m4a; case "mp4": .mp4; default: .mov }
        if let range { session.timeRange = range }
        await session.export()
        if session.status != .completed { throw session.error ?? Failure.unsupported }
    }

    private static func copyTracks(_ tracks: [AVAssetTrack], of asset: AVAsset, to final: URL, range: CMTimeRange?) async throws {
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: final, fileType: .m4a)
        if let range { reader.timeRange = range }
        var pipes: [(AVAssetReaderOutput, AVAssetWriterInput)] = []
        for track in tracks {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: try await track.load(.formatDescriptions).first)
            guard reader.canAdd(output), writer.canAdd(input) else { throw Failure.unsupported }
            reader.add(output)
            writer.add(input)
            pipes.append((output, input))
        }
        try await run(pipes, reader: reader, writer: writer, start: range?.start ?? .zero) { _ in }
    }

    // MARK: Converting

    private static let pcm: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
    ]

    private static func convert(_ source: URL, to final: URL, format: RecorderAudioFormat, bitRate: Int, edit: Edit,
                                progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        let picture = try await asset.loadTracks(withMediaType: .video).first
        let duration = try await asset.load(.duration)
        guard !sounds.isEmpty else { throw Failure.unreadable }

        let reader = try AVAssetReader(asset: asset)
        if let range = edit.range { reader.timeRange = range }
        let mixed = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: pcm)
        mixed.alwaysCopiesSampleData = false
        let mix = AVMutableAudioMix()
        mix.inputParameters = sounds.enumerated().map { index, track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(index < edit.volumes.count ? edit.volumes[index] : 1, at: .zero)
            return parameters
        }
        mixed.audioMix = mix
        guard reader.canAdd(mixed) else { throw Failure.unreadable }
        reader.add(mixed)

        let start = edit.range?.start ?? .zero
        let length = max((edit.range?.duration ?? duration).seconds, 0.001)
        let report: @Sendable (CMTime) -> Void = { progress(min(max(($0 - start).seconds / length, 0), 1)) }

        if final.pathExtension == "m4a" || picture != nil {
            try await writeMovie(reader: reader, sound: mixed, picture: picture, start: start, final: final, format: format, bitRate: bitRate, report: report)
        } else {
            try await Task.detached(priority: .userInitiated) {
                guard reader.startReading() else { throw reader.error ?? Failure.unreadable }
                if format == .mp3 { try writeMP3(mixed, to: final, bitRate: bitRate, report: report) }
                else { try writeAudioFile(mixed, to: final, format: format, bitRate: bitRate, report: report) }
                if reader.status == .failed { throw reader.error ?? Failure.unreadable }
            }.value
        }
    }

    private static func writeMovie(reader: AVAssetReader, sound: AVAssetReaderOutput, picture: AVAssetTrack?, start: CMTime, final: URL,
                                   format: RecorderAudioFormat, bitRate: Int, report: @escaping @Sendable (CMTime) -> Void) async throws {
        let type: AVFileType = switch final.pathExtension { case "m4a": .m4a; case "mp4": .mp4; default: .mov }
        let writer = try AVAssetWriter(outputURL: final, fileType: type)
        var pipes: [(AVAssetReaderOutput, AVAssetWriterInput)] = []
        if let picture {
            let output = AVAssetReaderTrackOutput(track: picture, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            let hint = try await picture.load(.formatDescriptions).first
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
            input.transform = try await picture.load(.preferredTransform)
            guard reader.canAdd(output), writer.canAdd(input) else { throw Failure.unsupported }
            reader.add(output)
            writer.add(input)
            pipes.append((output, input))
        }
        let settings = RecordingWriter.audioSettings(format, bitRate: bitRate, channels: 2)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        guard writer.canAdd(input) else { throw Failure.unsupported }
        writer.add(input)
        pipes.append((sound, input))
        try await run(pipes, reader: reader, writer: writer, start: start, report: report)
    }

    /// Moves every pipe's samples at once; the last pipe reports how far it is.
    private static func run(_ pipes: [(AVAssetReaderOutput, AVAssetWriterInput)], reader: AVAssetReader, writer: AVAssetWriter, start: CMTime,
                            report: @escaping @Sendable (CMTime) -> Void) async throws {
        guard reader.startReading() else { throw reader.error ?? Failure.unreadable }
        guard writer.startWriting() else { throw writer.error ?? Failure.unsupported }
        writer.startSession(atSourceTime: start)
        await withTaskGroup(of: Void.self) { group in
            for (index, pipe) in pipes.enumerated() {
                let box = UncheckedBox(pipe)
                let reports = index == pipes.count - 1
                group.addTask {
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        let queue = DispatchQueue(label: "app.cove.recorder.finish.\(index)")
                        nonisolated(unsafe) var ended = false
                        box.value.1.requestMediaDataWhenReady(on: queue) {
                            while !ended, box.value.1.isReadyForMoreMediaData {
                                if let sample = box.value.0.copyNextSampleBuffer(), box.value.1.append(sample) {
                                    if reports { report(sample.presentationTimeStamp) }
                                } else {
                                    ended = true
                                    box.value.1.markAsFinished()
                                    done.resume()
                                }
                            }
                        }
                    }
                }
            }
        }
        guard reader.status != .failed else { writer.cancelWriting(); throw reader.error ?? Failure.unreadable }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? Failure.unsupported }
    }

    private struct UncheckedBox<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    /// Interleaved stereo floats, piece by piece.
    private static func eachPiece(_ output: AVAssetReaderOutput, report: (CMTime) -> Void, _ body: (UnsafePointer<Float>, Int) throws -> Void) throws {
        while let sample = output.copyNextSampleBuffer() {
            try autoreleasepool {
                try sample.withAudioBufferList { list, _ in
                    guard let buffer = list.first, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
                    try body(data, Int(buffer.mDataByteSize) / 8)
                }
            }
            report(sample.presentationTimeStamp)
        }
    }

    private static func writeAudioFile(_ output: AVAssetReaderOutput, to final: URL, format: RecorderAudioFormat, bitRate: Int, report: (CMTime) -> Void) throws {
        var settings: [String: Any] = [AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2]
        if format == .flac {
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = 24
        } else {
            settings[AVFormatIDKey] = kAudioFormatOpus
            settings[AVEncoderBitRateKey] = bitRate * 1000
        }
        let file = try AVAudioFile(forWriting: final, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: true)
        try eachPiece(output, report: report) { data, frames in
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)), let to = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(frames)
            to[0].update(from: data, count: frames * 2)
            try file.write(from: buffer)
        }
        if #available(macOS 15, *) { file.close() }
    }

    private static func writeMP3(_ output: AVAssetReaderOutput, to final: URL, bitRate: Int, report: (CMTime) -> Void) throws {
        guard let lame = lame_init() else { throw Failure.unsupported }
        defer { lame_close(lame) }
        lame_set_in_samplerate(lame, 48_000)
        lame_set_out_samplerate(lame, 48_000)
        lame_set_num_channels(lame, 2)
        lame_set_brate(lame, Int32(bitRate))
        lame_set_quality(lame, 2)
        guard lame_init_params(lame) >= 0, FileManager.default.createFile(atPath: final.path, contents: nil) else { throw Failure.unsupported }
        let file = try FileHandle(forUpdating: final)
        defer { try? file.close() }
        var bytes = [UInt8]()
        try eachPiece(output, report: report) { data, frames in
            bytes.reserveCapacity(frames * 2 + 7200)
            if bytes.count < frames * 2 + 7200 { bytes = [UInt8](repeating: 0, count: frames * 2 + 7200) }
            let count = lame_encode_buffer_interleaved_ieee_float(lame, data, Int32(frames), &bytes, Int32(bytes.count))
            guard count >= 0 else { throw Failure.unsupported }
            try file.write(contentsOf: bytes.prefix(Int(count)))
        }
        if bytes.count < 7200 { bytes = [UInt8](repeating: 0, count: 7200) }
        let last = lame_encode_flush(lame, &bytes, Int32(bytes.count))
        if last > 0 { try file.write(contentsOf: bytes.prefix(Int(last))) }
        // The first frame was left empty for the length and the seek table.
        let tag = lame_get_lametag_frame(lame, &bytes, bytes.count)
        if tag > 0, tag <= bytes.count {
            try file.seek(toOffset: 0)
            try file.write(contentsOf: bytes.prefix(Int(tag)))
        }
    }
}
