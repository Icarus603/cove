import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

check("the managed folder is in Application Support", ScreenshotLocation.managedFolder.path.hasSuffix("/Application Support/Cove/Screenshots"))
check("a screenshot is a candidate", ScreenshotLocation.isCandidate(name: "Screenshot 2026-12-03 at 10.00.00.png"))
check("a recording is a candidate", ScreenshotLocation.isCandidate(name: "Screen Recording 2026-12-03.mov"))
check("a hidden file is not", !ScreenshotLocation.isCandidate(name: ".Screenshot.png"))
check("a .DS_Store is not", !ScreenshotLocation.isCandidate(name: ".DS_Store"))
check("a partial file is not", !ScreenshotLocation.isCandidate(name: "shot.png.part"))
check("an empty name is not", !ScreenshotLocation.isCandidate(name: ""))

let now = Date()
check("a file written a second ago is settled", ScreenshotLocation.isSettled(modified: now.addingTimeInterval(-1), now: now))
check("a file written just now is not", !ScreenshotLocation.isSettled(modified: now, now: now))
check("a file without a date is not", !ScreenshotLocation.isSettled(modified: nil, now: now))

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
