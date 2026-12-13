//
//  ExclusivePlayback.swift
//  boringNotch
//
//  When something starts playing, what played before is paused. macOS delivers a MediaRemote command only to the current
//  now-playing app, whichever app it is addressed to, so the earlier one is paused directly: Cove's Player in process, Spotify
//  and Music through their scripting, browsers by pausing the media in their tabs (which needs "Allow JavaScript from Apple
//  Events" switched on in the browser). Other apps offer no way to be paused from outside.
//

import AppKit

@MainActor
final class ExclusivePlayback {
    static let shared = ExclusivePlayback()

    private var rule = PlaybackRule()
    private var cove: String { Bundle.main.bundleIdentifier ?? "app.cove.notch" }

    private static let chromiumBrowsers = [
        "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
    ]
    private static let safari = "com.apple.Safari"
    private static let pauseMedia = "document.querySelectorAll('video,audio').forEach(m => m.pause())"

    /// The app that is scripted to pause `source`: a browser's web app is paused through its browser. `nil` when none can.
    nonisolated static func scriptTarget(for source: String) -> String? {
        if ["com.spotify.client", "com.apple.Music", safari].contains(source) { return source }
        return chromiumBrowsers.first { source == $0 || source.hasPrefix($0 + ".app.") }
    }

    func external(_ source: String, isPlaying: Bool) {
        apply(rule.report(source, isPlaying: isPlaying), startedBy: source)
    }

    func player(isPlaying: Bool) {
        apply(rule.report(cove, isPlaying: isPlaying), startedBy: cove)
    }

    private func apply(_ previous: String?, startedBy source: String) {
        guard let previous else { return }
        if previous == cove {
            PlayerEngine.shared.pause()
            return
        }
        if source == cove { MusicManager.shared.isPlaying = false }
        guard let target = Self.scriptTarget(for: previous),
              target != Self.scriptTarget(for: source),   // pausing a browser's tabs would stop the newcomer too
              !NSRunningApplication.runningApplications(withBundleIdentifier: target).isEmpty else { return }
        let script = Self.pauseScript(for: target)
        Task {
            do { try await AppleScriptHelper.executeVoid(script) }
            catch { Log.notice("could not pause \(target): \(error.localizedDescription)") }
        }
    }

    private static func pauseScript(for target: String) -> String {
        let perTab: String
        if chromiumBrowsers.contains(target) {
            perTab = "execute t javascript \"\(pauseMedia)\""
        } else if target == safari {
            perTab = "do JavaScript \"\(pauseMedia)\" in t"
        } else {
            return "tell application id \"\(target)\" to pause"
        }
        // One tab that refuses (an internal page) must not keep the others playing; if every tab refuses, say why.
        return """
        tell application id "\(target)"
            set done to 0
            set reason to ""
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        with timeout of 3 seconds
                            \(perTab)
                        end timeout
                        set done to done + 1
                    on error message
                        set reason to message
                    end try
                end repeat
            end repeat
            if done is 0 and reason is not "" then error reason
        end tell
        """
    }
}
