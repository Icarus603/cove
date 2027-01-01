//
//  MicrophoneCapture.swift
//  boringNotch
//
//  The microphone while recording, as 48 kHz mono stamped with the host clock, the clock the screen and the system's sound use. With
//  echo cancellation it goes through macOS's voice processing, which only works on the default input.
//

import AVFoundation

struct Microphone: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let kind: MicrophoneRules.Kind

    private init(_ device: AVCaptureDevice) {
        id = device.uniqueID
        name = device.localizedName
        kind = MicrophoneRules.kind(transport: UInt32(bitPattern: device.transportType))
    }

    /// Real microphones first, then virtual devices. Listing them does not open any.
    static func all() -> [Microphone] {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
            .filter { !MicrophoneRules.isHidden(name: $0.localizedName) }.map(Microphone.init)
        return found.filter { $0.kind != .virtual } + found.filter { $0.kind == .virtual }
    }

    /// The microphone `choice` stands for right now; one that is no longer connected falls back to the automatic one.
    static func resolve(_ choice: MicrophoneChoice, among devices: [Microphone] = Microphone.all()) -> Microphone? {
        if choice == .off { return nil }
        if case .device(let id) = choice, let chosen = devices.first(where: { $0.id == id }) { return chosen }
        let id = MicrophoneRules.automatic(default: AVCaptureDevice.default(for: .audio)?.uniqueID, from: devices.map { ($0.id, $0.kind) })
        return devices.first { $0.id == id }
    }

    var isSystemDefault: Bool { AVCaptureDevice.default(for: .audio)?.uniqueID == id }
}

final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case noDevice
        var errorDescription: String? { String(localized: "The microphone could not be started.") }
    }

    private let queue: DispatchQueue
    private let handler: (CMSampleBuffer) -> Void
    /// The name of the microphone in use, after it changed; nil when none is left.
    var onDeviceChange: ((String?) -> Void)?

    private var session: AVCaptureSession?
    private var engine: AVAudioEngine?
    private var deviceID: String?
    private var observer: NSObjectProtocol?
    private var engineObserver: NSObjectProtocol?
    private var ducking = RecorderDucking.medium

    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!

    init(queue: DispatchQueue, handler: @escaping (CMSampleBuffer) -> Void) {
        self.queue = queue
        self.handler = handler
    }

    func start(_ choice: MicrophoneChoice, echoCancellation: Bool, ducking: RecorderDucking) throws {
        guard let microphone = Microphone.resolve(choice), let device = AVCaptureDevice(uniqueID: microphone.id) else { throw Failure.noDevice }
        if echoCancellation, microphone.isSystemDefault, microphone.kind != .bluetooth {
            self.ducking = ducking
            try startEngine(ducking)
            // Headphones plugged in or out stop the engine without a word.
            engineObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] _ in
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.5) { self?.engineStopped() }
            }
            return
        }
        try startSession(device)
        watchDevice()
    }

    private func watchDevice() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: nil) { [weak self] note in
            guard let gone = note.object as? AVCaptureDevice else { return }
            DispatchQueue.global(qos: .userInitiated).async { self?.deviceLeft(gone.uniqueID) }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
        engineObserver = nil
        session?.stopRunning()
        session = nil
        stopEngine()
    }

    private func stopEngine() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        self.engine = nil
    }

    /// Goes on with the microphone that is right now, with echo cancellation where that still works.
    private func engineStopped() {
        guard engineObserver != nil, let engine, !engine.isRunning else { return }
        stopEngine()
        guard let next = Microphone.resolve(.automatic), let device = AVCaptureDevice(uniqueID: next.id) else { onDeviceChange?(nil); return }
        if next.isSystemDefault, next.kind != .bluetooth, (try? startEngine(ducking)) != nil {
            onDeviceChange?(next.name)
        } else if (try? startSession(device)) != nil {
            watchDevice()
            onDeviceChange?(next.name)
        } else {
            onDeviceChange?(nil)
        }
    }

    // MARK: Any device

    private func startSession(_ device: AVCaptureDevice) throws {
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Failure.noDevice }
        session.addInput(input)
        session.addOutput(output)
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        session.startRunning()
        guard session.isRunning else { throw Failure.noDevice }
        self.session = session
        deviceID = device.uniqueID
    }

    /// Headphones taken off in the middle of a meeting: the recording goes on with the next best microphone.
    private func deviceLeft(_ id: String) {
        guard id == deviceID, session != nil else { return }
        session?.stopRunning()
        session = nil
        Thread.sleep(forTimeInterval: 0.5)
        if observer != nil, let next = Microphone.resolve(.automatic), let device = AVCaptureDevice(uniqueID: next.id), (try? startSession(device)) != nil {
            onDeviceChange?(next.name)
        } else {
            onDeviceChange?(nil)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let clock = session?.synchronizationClock else { return }
        let time = clock.convertTime(sample.presentationTimeStamp, to: CMClock.hostTimeClock)
        if let moved = sample.moved(to: time) { handler(moved) }
    }

    // MARK: Echo cancellation

    private func startEngine(_ ducking: RecorderDucking) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        let level: AVAudioVoiceProcessingOtherAudioDuckingConfiguration.Level = switch ducking { case .low: .min; case .medium: .mid; case .high: .max }
        input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: level)
        // Voice processing reports every channel of the array; the cleaned voice is the first one.
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: Self.format) else { throw Failure.noDevice }
        input.installTap(onBus: 0, bufferSize: 1024, format: source) { [weak self] buffer, time in
            guard let self, let voice = Self.firstChannel(of: buffer, format: mono) else { return }
            let capacity = AVAudioFrameCount(Double(voice.frameLength) * 48_000 / mono.sampleRate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : voice
            }
            let stamp = CMClock.hostTimeClock.time(fromHostTime: time.hostTime)
            guard out.frameLength > 0, let sample = out.sampleBuffer(at: stamp) else { return }
            self.queue.async { self.handler(sample) }
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    private static func firstChannel(of buffer: AVAudioPCMBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let from = buffer.floatChannelData, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let to = copy.floatChannelData else { return nil }
        copy.frameLength = buffer.frameLength
        let step = buffer.stride
        for index in 0..<Int(buffer.frameLength) { to[0][index] = from[0][index * step] }
        return copy
    }
}

private extension CMClock {
    func time(fromHostTime host: UInt64) -> CMTime { CMClockMakeHostTimeFromSystemUnits(host) }
}

extension AVAudioPCMBuffer {
    func sampleBuffer(at time: CMTime) -> CMSampleBuffer? {
        guard let description = try? CMAudioFormatDescription(audioStreamBasicDescription: format.streamDescription.pointee) else { return nil }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(format.sampleRate)), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                                   formatDescription: description, sampleCount: CMItemCount(frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                   sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr, let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
                                                             bufferList: audioBufferList) == noErr else { return nil }
        return sample
    }
}
