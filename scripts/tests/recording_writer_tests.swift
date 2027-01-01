//  Writes real files with RecordingWriter and reads them back: every sound has to be where it was made, also after a pause in it.

import AVFoundation

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("\(ok ? "ok  " : "FAIL") \(name)\(ok || detail.isEmpty ? "" : ": \(detail)")")
    if !ok { failures += 1 }
}

func tone(at time: Double, channels: AVAudioChannelCount) -> CMSampleBuffer {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: channels, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
    buffer.frameLength = 4800
    for channel in 0..<Int(channels) { for frame in 0..<4800 { buffer.floatChannelData![channel][frame] = 0.5 * sinf(Float(frame) * 0.06) } }
    let description = try! CMAudioFormatDescription(audioStreamBasicDescription: format.streamDescription.pointee)
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 48_000), decodeTimeStamp: .invalid)
    CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: description,
                         sampleCount: 4800, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
    CMSampleBufferSetDataBufferFromAudioBufferList(sample!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList)
    return sample!
}

/// One sign for each tenth of a second of a track: # where there is sound.
func picture(_ track: AVAssetTrack, of asset: AVAsset) throws -> String {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
    reader.add(output)
    reader.startReading()
    var energy = [Double](repeating: 0, count: 40)
    while let sample = output.copyNextSampleBuffer() {
        let start = sample.presentationTimeStamp.seconds
        try sample.withAudioBufferList { list, _ in
            let data = list[0].mData!.assumingMemoryBound(to: Float.self)
            for frame in 0..<sample.numSamples { energy[min(Int((start + Double(frame) / 48_000) * 10), 39)] += Double(data[frame] * data[frame]) }
        }
    }
    return energy.map { $0 > 120 ? "#" : "." }.joined()
}

func tenths(_ range: Range<Int>) -> [Double] { range.map { Double($0) / 10 } }

for format in [RecorderAudioFormat.aac, .alac] {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("writer-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    var options = RecorderOptions()
    options.microphone = .automatic
    options.mixesMicrophone = false
    options.audioFormat = format
    let plan = RecordingPlan(source: .systemAudio, options: options)
    // The writer's clock is the host's: everything is placed just before now.
    let base = (CMClock.hostTimeClock.time.seconds - 4).rounded(.up) - 1
    let writer = try RecordingWriter(url: url, plan: plan, video: nil, systemAudio: true, microphone: true, options: options)
    let spoken = Set(tenths(5..<10) + tenths(30..<35))   // the microphone starts late and is silent in the middle
    for time in tenths(0..<35) {
        writer.systemAudio(tone(at: base + time, channels: 2))
        if spoken.contains(time) { writer.microphone(tone(at: base + time, channels: 1)) }
        try await Task.sleep(for: .milliseconds(5))
    }
    try await writer.finish()
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    let system = try picture(tracks[0], of: asset), microphone = try picture(tracks[1], of: asset)
    check("\(format): the Mac's sound runs through", system.hasPrefix(String(repeating: "#", count: 34)), system)
    check("\(format): the microphone is heard when it was spoken into", microphone.hasPrefix(".....#####....................#####"), microphone)
}

// Holes of 10 ms, each too small to be filled by itself: thirty of them must not add up to a third of a second.
do {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("writer-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let options = RecorderOptions()
    let base = (CMClock.hostTimeClock.time.seconds - 4).rounded(.up) - 1
    let writer = try RecordingWriter(url: url, plan: RecordingPlan(source: .systemAudio, options: options), video: nil, systemAudio: true, microphone: false, options: options)
    for index in 0...30 {
        writer.systemAudio(tone(at: base + Double(index) * 0.11, channels: 2))
        try await Task.sleep(for: .milliseconds(5))
    }
    try await writer.finish()
    let asset = AVURLAsset(url: url)
    let sound = try picture(try await asset.loadTracks(withMediaType: .audio)[0], of: asset)
    check("small holes do not add up", sound.hasPrefix(String(repeating: "#", count: 33)), sound)
}

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
