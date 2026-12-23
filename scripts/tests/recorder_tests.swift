import CoreMedia
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String, line: Int = #line) {
    if !ok { failures += 1; print("FAIL line \(line): \(name)") }
}
func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }
func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.0001 } ?? false }

// The clock: pauses are cut out.
var clock = RecordingClock()
check(clock.map(t(5)) == nil && clock.elapsed(at: t(5)) == 0, "nothing before the start")
clock.begin(at: t(10))
clock.begin(at: t(99))
check(clock.start == t(10), "the first start counts")
check(clock.map(t(9)) == nil, "samples from before the start are dropped")
check(near(clock.map(t(12))?.seconds, 12), "nothing moves without a pause")
clock.pause(at: t(15))
clock.pause(at: t(16))
check(clock.isPaused && clock.map(t(14))?.seconds == 14 && clock.map(t(17)) == nil, "a sample late from before the pause is kept, one from during it is not")
check(near(clock.elapsed(at: t(18)), 5), "the time stands still during a pause")
clock.resume(at: t(20))
clock.resume(at: t(30))
check(!clock.isPaused && near(clock.map(t(20))?.seconds, 15) && near(clock.map(t(21))?.seconds, 16), "the gap is closed")
check(clock.map(t(17)) == nil, "a late sample from the pause is still dropped")
clock.pause(at: t(22)); clock.resume(at: t(24))
check(near(clock.map(t(25))?.seconds, 18) && near(clock.elapsed(at: t(25)), 8), "two pauses add up")

// Which files are written.
var options = RecorderOptions()
check(!options.usesMicrophone, "the microphone is off unless asked for")
var plan = RecordingPlan(source: .systemAudio, options: options)
check(plan.finish == .rewrap && plan.workingAudio == .aac && plan.finalExtension == "m4a" && plan.workingExtension == "mov" && !plan.mixes, "AAC sound is only rewrapped")
options.audioFormat = .mp3
plan = RecordingPlan(source: .systemAudio, options: options)
check(plan.finish == .convert && plan.workingAudio == .alac && plan.finalExtension == "mp3", "MP3 is made from a lossless recording")
options.microphone = .automatic
options.audioFormat = .aac
plan = RecordingPlan(source: .systemAudio, options: options)
check(plan.mixes && plan.finish == .convert && plan.finalExtension == "m4a", "a microphone is mixed in afterwards")
options.mixesMicrophone = false
options.audioFormat = .flac
plan = RecordingPlan(source: .systemAudio, options: options)
check(!plan.mixes && plan.finalAudio == .alac && plan.finalExtension == "m4a" && plan.finish == .rewrap, "two tracks need an M4A")
options = RecorderOptions()
plan = RecordingPlan(source: .screen, options: options)
check(plan.finish == .keep && plan.workingExtension == "mp4" && plan.finalAudio == .aac, "a film without a microphone is ready as it is")
options.alpha = true
check(RecordingPlan(source: .window, options: options).finalExtension == "mov", "transparency needs a MOV")
options = RecorderOptions(); options.microphone = .automatic; options.systemAudio = false
plan = RecordingPlan(source: .screen, options: options)
check(!plan.mixes && plan.finish == .keep, "one sound needs no mixing")
options.audioFormat = .opus
check(RecordingPlan(source: .screen, options: options).finalAudio == .aac, "Opus stands for AAC in a film")
check((try? JSONDecoder().decode(RecordingPlan.self, from: JSONEncoder().encode(plan))) == plan, "a plan survives being written down")

// Microphones: a Bluetooth headset's is never opened by itself.
typealias Kind = MicrophoneRules.Kind
let all: [(id: String, kind: Kind)] = [("meeting", .virtual), ("mac", .builtIn), ("headset", .bluetooth), ("usb", .other)]
check(MicrophoneRules.automatic(default: "headset", from: all) == "mac", "the Mac's microphone instead of a Bluetooth headset's")
check(MicrophoneRules.automatic(default: "meeting", from: all) == "mac", "the Mac's microphone instead of a virtual device")
check(MicrophoneRules.automatic(default: "usb", from: all) == "usb", "a real default is kept")
check(MicrophoneRules.automatic(default: "headset", from: [("headset", .bluetooth)]) == "headset", "a headset when there is nothing else")
check(MicrophoneRules.automatic(default: String?.none, from: []) == nil, "no microphone at all")
check(MicrophoneRules.kind(transport: 1_651_275_109) == .bluetooth && MicrophoneRules.kind(transport: 1_651_274_862) == .builtIn
      && MicrophoneRules.kind(transport: 1_986_622_068) == .virtual && MicrophoneRules.kind(transport: 0x7573_6220) == .other, "transport codes")

// Sizes and rates.
check(RecorderMath.even(401.9) == 400 && RecorderMath.even(1) == 2, "even sizes")
check(RecorderMath.pixelSize(points: CGSize(width: 1512, height: 982), scale: 2, fullResolution: true) == (3024, 1964), "Retina")
check(RecorderMath.pixelSize(points: CGSize(width: 1512, height: 982), scale: 2, fullResolution: false) == (1512, 982), "normal")
check(RecorderMath.codec(.h264, width: 5120, height: 2880, hdr: false, alpha: false) == .hevc, "5K needs HEVC")
check(RecorderMath.codec(.h264, width: 3024, height: 1964, hdr: false, alpha: false) == .h264, "H.264 where it fits")
check(RecorderMath.codec(.h264, width: 800, height: 600, hdr: true, alpha: false) == .hevc, "HDR needs HEVC")
let rates = RecorderVideoQuality.allCases.map { RecorderMath.videoBitRate(width: 3024, height: 1964, frameRate: 60, codec: .hevc, quality: $0, hdr: false) }
check(rates == rates.sorted() && rates[2] > 15_000_000 && rates[2] < 60_000_000, "bit rates grow with quality")
check(RecorderMath.audioBitRate(320, channels: 1) == 160_000 && RecorderMath.audioBitRate(320, channels: 2) == 320_000, "one channel's limit")

let display = CGRect(x: 1512, y: -200, width: 1920, height: 1080)
check(RecorderMath.areaOnDisplay(CGRect(x: 1612, y: 680, width: 300, height: 100), screenFrame: display) == CGRect(x: 100, y: 100, width: 300, height: 100), "an area from its display's top left")
check(RecorderMath.areaOnDisplay(CGRect(x: 1400, y: 800, width: 300, height: 200), screenFrame: display) == CGRect(x: 0, y: 0, width: 188, height: 80), "an area is cut at the display's edge")
check(RecorderMath.areaOnDisplay(CGRect(x: 0, y: 0, width: 10, height: 10), screenFrame: display) == .zero, "an area elsewhere is nothing")

// Text.
check(RecorderMath.clock(7.9) == "0:07" && RecorderMath.clock(754) == "12:34" && RecorderMath.clock(3723) == "1:02:03" && RecorderMath.clock(-1) == "0:00", "the time")
check(RecorderMath.timestamp(Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "Asia/Shanghai")!) == "1970-01-01 08.00.00", "the name's time")
check(RecorderMath.freeName("a", extension: "m4a") { ["a.m4a", "a 2.m4a"].contains($0) } == "a 3.m4a", "a free name")
check(RecorderMath.level(rms: 0) == 0 && RecorderMath.level(rms: 1) == 1 && near(RecorderMath.level(rms: 0.001), 0), "loudness")

if failures > 0 { print("\(failures) failed"); exit(1) }
print("recorder tests ok")
