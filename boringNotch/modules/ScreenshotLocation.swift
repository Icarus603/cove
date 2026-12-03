//
//  ScreenshotLocation.swift
//  boringNotch
//
//  Where the system saves screenshots, and whether one counts as just taken. Kept apart from the watcher so scripts/test-screenshots.sh
//  can compile it alone.
//

import Foundation

/// Where the system saves screenshots: the `location` of `com.apple.screencapture`, the Desktop when it is not set.
enum ScreenshotLocation {
    static func folder(preference: String? = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")) -> URL {
        if let preference, !preference.isEmpty {
            return URL(fileURLWithPath: (preference as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Desktop", isDirectory: true)
    }

    /// A screenshot older than this when Spotlight reports it was not just taken (an old file the index only now noticed).
    static let freshness: TimeInterval = 60

    static func isFresh(created: Date?, now: Date = Date()) -> Bool {
        guard let created else { return false }
        let age = now.timeIntervalSince(created)
        return age >= -5 && age <= freshness
    }
}
