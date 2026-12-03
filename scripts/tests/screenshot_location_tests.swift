import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first!.path
check("no preference means the Desktop", ScreenshotLocation.folder(preference: nil).path == desktop)
check("an empty preference means the Desktop", ScreenshotLocation.folder(preference: "").path == desktop)
check("a set folder is used", ScreenshotLocation.folder(preference: "/tmp/shots").path == "/tmp/shots")
check("a tilde is expanded", ScreenshotLocation.folder(preference: "~/Pictures/Shots").path == NSHomeDirectory() + "/Pictures/Shots")

let now = Date()
check("a file made just now is fresh", ScreenshotLocation.isFresh(created: now.addingTimeInterval(-2), now: now))
check("a file with a little clock skew is fresh", ScreenshotLocation.isFresh(created: now.addingTimeInterval(2), now: now))
check("a file from an hour ago is not", !ScreenshotLocation.isFresh(created: now.addingTimeInterval(-3600), now: now))
check("a file from the future is not", !ScreenshotLocation.isFresh(created: now.addingTimeInterval(600), now: now))
check("a file without a date is not", !ScreenshotLocation.isFresh(created: nil, now: now))

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
