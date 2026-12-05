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

check("Recovered files is a recovered folder", ScreenshotLocation.isRecoveredFolder(name: "Recovered files"))
check("Recovered files 2 is too", ScreenshotLocation.isRecoveredFolder(name: "Recovered files 2"))
check("a user folder in the Trash is not", !ScreenshotLocation.isRecoveredFolder(name: "Recovered filesystem notes"))
check("a thumbnail folder is a leftover", ScreenshotLocation.isThumbnailLeftover(name: "NSIRD_screencaptureui_0O3TvX"))
check("another app's temporary folder is not", !ScreenshotLocation.isThumbnailLeftover(name: "NSIRD_Preview_0O3TvX"))
check("a screenshot itself is not", !ScreenshotLocation.isThumbnailLeftover(name: "Screenshot 2026-12-03 at 10.00.00.png"))
check("a folder with only .DS_Store is empty", ScreenshotLocation.isEmptyRecoveredFolder(contents: [".DS_Store"]))
check("a folder with other files is not", !ScreenshotLocation.isEmptyRecoveredFolder(contents: [".DS_Store", "Untitled.rtf"]))

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
