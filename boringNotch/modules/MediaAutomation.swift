//
//  MediaAutomation.swift
//  boringNotch
//
//  Spotify and Music will not seek over MediaRemote, and pausing an app that is no longer the now-playing one only works
//  through scripting, so both need macOS Automation access. The system prompt is raised here, the moment such an app becomes
//  the playing source, never in the middle of a drag on the progress bar. A seek without the grant falls back to MediaRemote
//  instead of asking.
//

import AppKit
import CoreServices

enum MediaAutomation {
    /// Scripting name for the apps that need it; `nil` for everything else.
    static func scriptName(for bundleID: String?) -> String? {
        switch bundleID {
        case "com.spotify.client": "Spotify"
        case "com.apple.Music": "Music"
        default: nil
        }
    }

    private static func status(for bundleID: String, ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
    }

    static func isGranted(_ bundleID: String) -> Bool {
        status(for: bundleID, ask: false) == noErr
    }

    /// Raises the one-time system prompt if the app is running and the question was never answered.
    static func requestIfNeeded(_ bundleID: String?) {
        guard let bundleID = bundleID.flatMap(ExclusivePlayback.scriptTarget(for:)),
              NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bundleID }) else { return }
        DispatchQueue.global(qos: .utility).async {
            if status(for: bundleID, ask: false) == OSStatus(errAEEventWouldRequireUserConsent) {
                _ = status(for: bundleID, ask: true)
            }
        }
    }
}
