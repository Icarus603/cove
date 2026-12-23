import CoreGraphics
import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print("\(ok ? "ok  " : "FAIL") \(name)")
    if !ok { failures += 1 }
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("viewer-tests-\(UUID().uuidString)", isDirectory: true)
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for name in ["a10.PNG", "a9.jpg", "clip.mov", "song.mp3", "other.flac", "notes.txt", "main.ts", "module.mts", ".hidden.png", "raw.cr2", "movie.mkv"] {
    try! Data().write(to: folder.appendingPathComponent(name))
}
func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

check("kinds go by extension, in any case", ViewerFiles.kind(of: file("a10.PNG")) == .image && ViewerFiles.kind(of: file("clip.mov")) == .video && ViewerFiles.kind(of: file("song.mp3")) == .audio)
check("camera raw is a picture", ViewerFiles.kind(of: file("raw.cr2")) == .image)
check("TypeScript is not a video", ViewerFiles.kind(of: file("main.ts")) == nil && ViewerFiles.kind(of: file("module.mts")) == nil)
check("text and extensionless files are nothing", ViewerFiles.kind(of: file("notes.txt")) == nil && ViewerFiles.kind(of: file("README")) == nil)
let seen = ViewerFiles.neighbours(of: file("a9.jpg"), kind: .image).map(\.lastPathComponent)
check("a picture goes on through pictures and videos in name order", seen == ["a9.jpg", "a10.PNG", "clip.mov", "raw.cr2"])
check("sound goes on through sound", ViewerFiles.neighbours(of: file("song.mp3"), kind: .audio).map(\.lastPathComponent) == ["other.flac", "song.mp3"])
check("the opened file is the very URL that was asked for", ViewerFiles.neighbours(of: file("a9.jpg"), kind: .image).contains(file("a9.jpg")))
check("an unreadable folder leaves the file alone", ViewerFiles.neighbours(of: URL(fileURLWithPath: "/no/such/x.png"), kind: .image).count == 1)
let room = CGSize(width: 1400, height: 900), least = CGSize(width: 420, height: 300)
check("a large picture keeps its shape inside the screen", ViewerFiles.windowSize(for: CGSize(width: 6000, height: 4000), available: room, minimum: least) == CGSize(width: 1350, height: 900))
check("a picture that fits is not enlarged", ViewerFiles.windowSize(for: CGSize(width: 800, height: 600), available: room, minimum: least) == CGSize(width: 800, height: 600))
check("an icon gets the smallest window", ViewerFiles.windowSize(for: CGSize(width: 64, height: 64), available: room, minimum: least) == least)
try? FileManager.default.removeItem(at: folder)
exit(failures == 0 ? 0 : 1)
