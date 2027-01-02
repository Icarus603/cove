//
//  NowPlayingController.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import AppKit
import Combine
import Foundation

final class NowPlayingController: ObservableObject, MediaControllerProtocol {
    func updatePlaybackInfo() async {
        await fetchFavoriteStateIfSupported()
    }

    // MARK: - Properties
    @Published private(set) var playbackState: PlaybackState = .init(
        bundleIdentifier: "com.apple.Music"
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    var supportsVolumeControl: Bool {
        let bundleID = playbackState.bundleIdentifier
        return bundleID == "com.apple.Music" || bundleID == "com.spotify.client"
    }

    var supportsFavorite: Bool {
        let bundleID = playbackState.bundleIdentifier
        return bundleID == "com.apple.Music"
    }

    func setFavorite(_ favorite: Bool) async {
        let bundleID = playbackState.bundleIdentifier
        
        if bundleID == "com.apple.Music" {
            let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
            if !runningApps.isEmpty {
                let script = """
                tell application "Music"
                    try
                        set favorited of current track to \(favorite ? "true" : "false")
                    end try
                end tell
                """
                try? await AppleScriptHelper.executeVoid(script)
            }
        }
        
        // Update the favorite state locally and fetch updated info
        try? await Task.sleep(for: .milliseconds(150))
        await updatePlaybackInfo()
    }

    private var lastMusicItem:
        (title: String, artist: String, album: String, duration: TimeInterval, artworkData: Data?)?

    // MARK: - Media Remote Functions
    private let mediaRemoteBundle: CFBundle
    private let MRMediaRemoteSendCommandFunction: @convention(c) (Int, AnyObject?) -> Void
    private let MRMediaRemoteSetElapsedTimeFunction: @convention(c) (Double) -> Void
    private let MRMediaRemoteSetShuffleModeFunction: @convention(c) (Int) -> Void
    private let MRMediaRemoteSetRepeatModeFunction: @convention(c) (Int) -> Void

    private var process: Process?
    private var pipeHandler: JSONLinesPipeHandler?
    private static let timestampFormatter = ISO8601DateFormatter()
    private var streamTask: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?

    /// Ends the adapter and the stream. The controller that replaces this one calls it: the stream task holds the controller
    /// for as long as it reads, so waiting for deinit would keep the adapter alive for ever.
    func stop() {
        modesPoller?.cancel()
        modesPoller = nil
        streamTask?.cancel()
        streamTask = nil
        if let observer = terminationObserver { NotificationCenter.default.removeObserver(observer); terminationObserver = nil }
        if let pipeHandler { Task { await pipeHandler.close() } }
        if let process, process.isRunning { process.terminate() }
        process = nil
        pipeHandler = nil
    }

    /// An adapter left behind by an earlier run (a quit, an update, a crash) has no parent any more and streams for ever. Ends
    /// every such adapter that belongs to a Cove, once at launch.
    static func endOrphanedAdapters() {
        Task.detached(priority: .utility) {
            let ps = Process()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-axo", "pid=,ppid=,command="]
            let pipe = Pipe()
            ps.standardOutput = pipe
            guard (try? ps.run()) != nil else { return }
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            ps.waitUntilExit()
            for line in output.split(separator: "\n") {
                let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                guard parts.count == 3, let pid = Int32(parts[0]), parts[1] == "1",
                      parts[2].contains("mediaremote-adapter.pl"), parts[2].contains("/Cove.app/") else { continue }
                kill(pid, SIGTERM)
            }
        }
    }

    // MARK: - Initialization
    init?() {
        guard
            let bundle = CFBundleCreate(
                kCFAllocatorDefault,
                NSURL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")),
            let MRMediaRemoteSendCommandPointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSendCommand" as CFString),
            let MRMediaRemoteSetElapsedTimePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetElapsedTime" as CFString),
            let MRMediaRemoteSetShuffleModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetShuffleMode" as CFString),
            let MRMediaRemoteSetRepeatModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetRepeatMode" as CFString)
            
        else { return nil }

        mediaRemoteBundle = bundle
        MRMediaRemoteSendCommandFunction = unsafeBitCast(
            MRMediaRemoteSendCommandPointer, to: (@convention(c) (Int, AnyObject?) -> Void).self)
        MRMediaRemoteSetElapsedTimeFunction = unsafeBitCast(
            MRMediaRemoteSetElapsedTimePointer, to: (@convention(c) (Double) -> Void).self)
        MRMediaRemoteSetShuffleModeFunction = unsafeBitCast(
            MRMediaRemoteSetShuffleModePointer, to: (@convention(c) (Int) -> Void).self)
        MRMediaRemoteSetRepeatModeFunction = unsafeBitCast(
            MRMediaRemoteSetRepeatModePointer, to: (@convention(c) (Int) -> Void).self)

        Task { await setupNowPlayingObserver() }
        startModesPollerIfNeeded()
    }

    deinit {
        streamTask?.cancel()
        
        if let pipeHandler = self.pipeHandler {
            Task { await pipeHandler.close()
            }
        }
        
        if let process = self.process, process.isRunning {
            process.terminate()   // no waitUntilExit: deinit must not block
        }
        if let observer = terminationObserver { NotificationCenter.default.removeObserver(observer) }

        self.process = nil
        self.pipeHandler = nil
    }

    // MARK: - Protocol Implementation
    /// Playback commands go through the bundled adapter: macOS 15.4 and later ignore MediaRemote commands that an app sends
    /// itself (they return without doing anything), while the adapter's helper process is allowed to send them.
    /// `onFailure` runs on the main actor when the command could not be sent, so a guess shown in the meantime can be undone.
    private static func adapter(_ arguments: String..., onFailure: (@MainActor @Sendable () -> Void)? = nil) {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = Bundle.main.privateFrameworksPath?.appending("/MediaRemoteAdapter.framework") else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script.path, framework] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            guard finished.terminationStatus != 0 else { return }
            Log.debug("mediaremote-adapter \(arguments.joined(separator: " ")) failed with status \(finished.terminationStatus)")
            if let onFailure { Task { @MainActor in onFailure() } }
        }
        do { try process.run() } catch {
            Log.debug("mediaremote-adapter could not start: \(error)")
            if let onFailure { Task { @MainActor in onFailure() } }
        }
    }

    /// The button flips at once; the adapter's next report confirms it, and a failed send puts it back.
    private func setPlayingGuess(_ playing: Bool) {
        playbackState.isPlaying = playing
    }

    func play() async {
        setPlayingGuess(true)
        Self.adapter("send", "0") { [weak self] in self?.setPlayingGuess(false) }
    }

    func pause() async {
        setPlayingGuess(false)
        Self.adapter("send", "1") { [weak self] in self?.setPlayingGuess(true) }
    }

    func togglePlay() async {
        let was = playbackState.isPlaying
        setPlayingGuess(!was)
        Self.adapter("send", "2") { [weak self] in self?.setPlayingGuess(was) }
    }

    func nextTrack() async {
        Self.adapter("send", "4")
    }

    func previousTrack() async {
        Self.adapter("send", "5")
    }

    func seek(to time: Double) async {
        // Spotify and Music refuse a seek over MediaRemote (the adapter exits 1); their own scripting does it, once allowed.
        let bundleID = playbackState.bundleIdentifier
        if let app = MediaAutomation.scriptName(for: bundleID),
           MediaAutomation.isGranted(bundleID) {
            try? await AppleScriptHelper.executeVoid("tell application \"\(app)\" to set player position to \(time)")
            return
        }
        Self.adapter("seek", String(Int(max(0, time) * 1_000_000))) // the adapter takes microseconds
    }

    func isActive() -> Bool {
        return true
    }
    
    private var modesHoldUntil = Date.distantPast
    private var modesPoller: Task<Void, Never>?

    /// While Spotify or Music is the source, its repeat and shuffle are read from the app: MediaRemote reports neither, so a
    /// change made inside the app itself would never reach the notch otherwise. A press of ours is not overwritten for a moment.
    private func startModesPollerIfNeeded() {
        guard modesPoller == nil else { return }
        // Shuffle and repeat are only shown in the open notch, so the app is read only then: a script every 250 ms while the
        // notch is closed kept Cove at several percent of a core for as long as Spotify played. Within a second of opening
        // the notch the modes are read again.
        modesPoller = Task { [weak self] in
            while !Task.isCancelled {
                let open = await AppModules.isNotchOpen
                try? await Task.sleep(for: .milliseconds(open ? 250 : 1000))
                guard let self else { return }
                guard await AppModules.isNotchOpen else { continue }
                switch self.playbackState.bundleIdentifier {
                case "com.spotify.client":
                    guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty else { continue }
                    await self.syncSpotifyModes()
                case "com.apple.Music":
                    await self.syncMusicModes()
                default:
                    continue
                }
            }
        }
    }

    private var musicModesInFlight = false

    /// Music's scripting knows all three repeat modes, shuffle and the favourite mark, and answers in about 25 ms. The timeout
    /// keeps a Music that is busy starting up from holding the ticks back for long.
    private func syncMusicModes() async {
        let music = "com.apple.Music"
        guard !musicModesInFlight, Date() >= modesHoldUntil,
              !NSRunningApplication.runningApplications(withBundleIdentifier: music).isEmpty,
              MediaAutomation.isGranted(music) else { return }
        musicModesInFlight = true   // one read at a time: a track change brings a burst of reports
        defer { musicModesInFlight = false }
        let r = try? await AppleScriptHelper.execute("""
            with timeout of 2 seconds
                tell application "Music"
                    set liked to false
                    try
                        set liked to favorited of current track
                    end try
                    return {song repeat is one, song repeat is all, shuffle enabled, liked}
                end tell
            end timeout
            """)
        guard let r, r.numberOfItems == 4,
              playbackState.bundleIdentifier == music,
              Date() >= modesHoldUntil else { return }   // the user pressed while the read was in flight
        let mode: RepeatMode = r.atIndex(1)?.booleanValue == true ? .one : r.atIndex(2)?.booleanValue == true ? .all : .off
        let shuffled = r.atIndex(3)?.booleanValue ?? false
        let liked = r.atIndex(4)?.booleanValue ?? false
        if playbackState.repeatMode != mode { playbackState.repeatMode = mode }
        if playbackState.isShuffled != shuffled { playbackState.isShuffled = shuffled }
        if playbackState.isFavorite != liked { playbackState.isFavorite = liked }
    }

    private var spotifyWebCheckedAt = Date.distantPast
    private var spotifyWebInFlight = false
    private var spotifyScriptRepeat: Bool?
    private var spotifyWebWanted = false

    /// Scripting is local (about 15 ms), so it is read every tick and shuffle follows Spotify at once. It cannot tell the repeat modes
    /// apart, so the Web API (a network round trip) is asked on its own, never holding the ticks back.
    private func syncSpotifyModes() async {
        guard Date() >= modesHoldUntil else { return }
        let r = try? await AppleScriptHelper.execute("tell application \"Spotify\" to return {repeating, shuffling}")
        guard Date() >= modesHoldUntil else { return }   // the user pressed while the read was in flight
        let scriptRepeat = r?.atIndex(1)?.booleanValue
        let connected = await SpotifyWebAPI.shared.isConnected
        var state = playbackState
        if let shuffled = r?.atIndex(2)?.booleanValue { state.isShuffled = shuffled }
        if let scriptRepeat {
            // Scripting says "repeating" for both all and single-track, so once connected it only tells that something changed;
            // the mode itself comes from the Web API alone (mixing the two made the icon flip back and forth)
            if connected {
                if scriptRepeat != spotifyScriptRepeat { spotifyWebWanted = true }
            } else {
                state.repeatMode = scriptRepeat ? .all : .off
            }
            spotifyScriptRepeat = scriptRepeat
        }
        if state.repeatMode != playbackState.repeatMode || state.isShuffled != playbackState.isShuffled {
            playbackState.repeatMode = state.repeatMode
            playbackState.isShuffled = state.isShuffled
        }
        if connected, !spotifyWebInFlight, spotifyWebWanted || Date().timeIntervalSince(spotifyWebCheckedAt) >= 1 {
            spotifyWebWanted = false
            spotifyWebInFlight = true
            spotifyWebCheckedAt = Date()
            Task {
                defer { spotifyWebInFlight = false }
                guard let name = await SpotifyWebAPI.shared.repeatState(), Date() >= modesHoldUntil else { return }
                let mode: RepeatMode = name == "track" ? .one : name == "context" ? .all : .off
                if playbackState.repeatMode != mode { playbackState.repeatMode = mode }
            }
        }
    }

    func toggleShuffle() async {
        // MRMediaRemoteSendCommandFunction(6, nil)
        if playbackState.bundleIdentifier == "com.spotify.client" {   // Spotify ignores MediaRemote shuffle
            // The icon flips at once from what the notch already knows, then Spotify is told the explicit new value
            // (reading Spotify first is slow, and it updates `shuffling` late, so quick presses would read a stale value)
            let target = !playbackState.isShuffled
            playbackState.isShuffled = target
            modesHoldUntil = Date().addingTimeInterval(4)
            try? await AppleScriptHelper.executeVoid("tell application \"Spotify\" to set shuffling to \(target ? "true" : "false")")
            return
        }
        modesHoldUntil = Date().addingTimeInterval(1)   // the app takes a moment to report the new value
        Self.adapter("shuffle", playbackState.isShuffled ? "1" : "3")
        playbackState.isShuffled.toggle()
    }
    
    func toggleRepeat() async {
        // MRMediaRemoteSendCommandFunction(7, nil)
        if playbackState.bundleIdentifier == "com.spotify.client" {   // Spotify ignores MediaRemote repeat
            let web = SpotifyWebAPI.shared
            if await web.isConnected {
                // Connected: the Web API knows all three modes (off, all, one)
                let previous = playbackState.repeatMode
                let next: RepeatMode = previous == .off ? .all : previous == .all ? .one : .off
                playbackState.repeatMode = next
                modesHoldUntil = Date().addingTimeInterval(4)
                if await !web.setRepeat(next == .one ? "track" : next == .all ? "context" : "off") {
                    playbackState.repeatMode = previous
                    modesHoldUntil = .distantPast
                }
                return
            }
            // Not connected: its scripting only knows on/off. Flip at once from what the notch knows, then send the explicit value
            let target: RepeatMode = playbackState.repeatMode == .off ? .all : .off
            playbackState.repeatMode = target
            modesHoldUntil = Date().addingTimeInterval(4)
            try? await AppleScriptHelper.executeVoid("tell application \"Spotify\" to set repeating to \(target == .all ? "true" : "false")")
            return
        }
        modesHoldUntil = Date().addingTimeInterval(1)
        let newRepeatMode = (playbackState.repeatMode == .off) ? 3 : (playbackState.repeatMode.rawValue - 1)
        playbackState.repeatMode = RepeatMode(rawValue: newRepeatMode) ?? .off
        Self.adapter("repeat", String(newRepeatMode))
    }
    
    func setVolume(_ level: Double) async {
        // MediaRemote framework doesn't provide direct volume control for the active audio session
        // As a workaround, try to control the currently active music app directly
        let clampedLevel = max(0.0, min(1.0, level))
        let volumePercentage = Int(clampedLevel * 100)
        
        let bundleID = playbackState.bundleIdentifier
        if !bundleID.isEmpty {
            if bundleID == "com.apple.Music" {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
                if !runningApps.isEmpty {
                    let script = "tell application \"Music\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            } else if bundleID == "com.spotify.client" {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client")
                if !runningApps.isEmpty {
                    let script = "tell application \"Spotify\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            }
        }
        
        playbackState.volume = clampedLevel
    }
    
    // MARK: - Setup Methods
    private func setupNowPlayingObserver() async {
        let process = Process()
        guard
            let scriptURL = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
            let frameworkPath = Bundle.main.privateFrameworksPath?.appending("/MediaRemoteAdapter.framework")
        else {
            assertionFailure("Could not find mediaremote-adapter.pl script or framework path")
            return
        }
        
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // MediaRemote sends a burst of frames when the playback position moves; the adapter can merge them for us.
        process.arguments = [scriptURL.path, frameworkPath, "stream", "--debounce=250"]
        
        let pipeHandler = JSONLinesPipeHandler()
        process.standardOutput = await pipeHandler.getPipe()
        
        self.process = process
        self.pipeHandler = pipeHandler

        do {
            try process.run()
            // Quitting the app does not run deinit, and the adapter would outlive it for good: end it with the app.
            terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak process] _ in
                process?.terminate()
            }
            streamTask = Task { [weak self] in
                await self?.processJSONStream()
            }
        } catch {
            assertionFailure("Failed to launch mediaremote-adapter.pl: \(error)")
        }
    }

    // MARK: - Async Stream Processing
    private func processJSONStream() async {
        guard let pipeHandler = self.pipeHandler else { return }
        
        await pipeHandler.readJSONLines(as: NowPlayingUpdate.self) { [weak self] update in
            await self?.handleAdapterUpdate(update)
        }
    }

    // MARK: - Update Methods
    /// The last report while it was Cove's own Player, which is not published. The adapter's next lines say only what changed in it:
    /// laid over the published state instead, "playing" alone made it look as if another app had started, and Home left the Player.
    private var ownReport: PlaybackState?

    private func handleAdapterUpdate(_ update: NowPlayingUpdate) async {
        let payload = update.payload
        let diff = update.diff ?? false
        let base = ownReport ?? playbackState

        var newPlaybackState = PlaybackState(bundleIdentifier: base.bundleIdentifier)
        
        newPlaybackState.title = payload.title ?? (diff ? base.title : "")
        newPlaybackState.artist = payload.artist ?? (diff ? base.artist : "")
        newPlaybackState.album = payload.album ?? (diff ? base.album : "")
        newPlaybackState.duration = payload.duration ?? (diff ? base.duration : 0)
        
        if let elapsedTime = payload.elapsedTime {
            newPlaybackState.currentTime = elapsedTime
        } else if diff {
            if payload.playing == false {
                let timeSinceLastUpdate = Date().timeIntervalSince(base.lastUpdated)
                newPlaybackState.currentTime = base.currentTime + (base.playbackRate * timeSinceLastUpdate)
            } else {
                newPlaybackState.currentTime = base.currentTime
            }
        } else {
            newPlaybackState.currentTime = 0
        }

        
        if let shuffleMode = payload.shuffleMode {
            newPlaybackState.isShuffled = shuffleMode != 1
        } else if !diff {
            newPlaybackState.isShuffled = false
        } else {
            newPlaybackState.isShuffled = base.isShuffled
        }
        if let repeatModeValue = payload.repeatMode {
            newPlaybackState.repeatMode = RepeatMode(rawValue: repeatModeValue) ?? .off
        } else if !diff {
            newPlaybackState.repeatMode = .off
        } else {
            newPlaybackState.repeatMode = base.repeatMode
        }

        if let artworkDataString = payload.artworkData {
            newPlaybackState.artwork = Data(
                base64Encoded: artworkDataString.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else if diff {
            // A diff leaves out what has not changed
            newPlaybackState.artwork = base.artwork
        }

        if let dateString = payload.timestamp,
           let date = Self.timestampFormatter.date(from: dateString) {
            newPlaybackState.lastUpdated = date
        } else if !diff {
            newPlaybackState.lastUpdated = Date()
        } else {
            newPlaybackState.lastUpdated = base.lastUpdated
        }

        newPlaybackState.playbackRate = payload.playbackRate ?? (diff ? base.playbackRate : 1.0)
        newPlaybackState.isPlaying = payload.playing ?? (diff ? base.isPlaying : false)
        newPlaybackState.bundleIdentifier = (
            payload.parentApplicationBundleIdentifier ??
            payload.bundleIdentifier ??
            (diff ? base.bundleIdentifier : "")
        )
        
        newPlaybackState.volume = payload.volume ?? (diff ? base.volume : 0.5)

        if let ownBundleId = Bundle.main.bundleIdentifier,
           newPlaybackState.bundleIdentifier.caseInsensitiveCompare(ownBundleId) == .orderedSame {
            ownReport = newPlaybackState
            if self.playbackState.isPlaying {
                var cleared = self.playbackState
                cleared.isPlaying = false
                self.playbackState = cleared
            }
            return
        }
        ownReport = nil

        if newPlaybackState.bundleIdentifier == "com.spotify.client",
           NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.spotify.client" }) {
            // MediaRemote reports no repeat/shuffle for Spotify: read them from Spotify itself
            let r = try? await AppleScriptHelper.execute("tell application \"Spotify\" to return {repeating, shuffling}")
            if let r, r.numberOfItems >= 2 {
                newPlaybackState.repeatMode = (r.atIndex(1)?.booleanValue ?? false) ? .all : .off
                newPlaybackState.isShuffled = r.atIndex(2)?.booleanValue ?? false
            }
            if Date() < modesHoldUntil {   // just pressed here: Spotify may not have caught up yet
                newPlaybackState.repeatMode = self.playbackState.repeatMode
                newPlaybackState.isShuffled = self.playbackState.isShuffled
            } else if await SpotifyWebAPI.shared.isConnected {
                // Scripting cannot tell single-track repeat from off: keep what the Web API last said, and refresh it now and then
                newPlaybackState.repeatMode = self.playbackState.repeatMode
            }
        }

        if newPlaybackState.bundleIdentifier == "com.apple.Music", self.playbackState.bundleIdentifier == "com.apple.Music" {
            // MediaRemote reports none of these for Music: keep what Music itself last said until it is read again below
            newPlaybackState.repeatMode = self.playbackState.repeatMode
            newPlaybackState.isShuffled = self.playbackState.isShuffled
            newPlaybackState.isFavorite = self.playbackState.isFavorite
                && newPlaybackState.title == self.playbackState.title && newPlaybackState.album == self.playbackState.album
        }

        self.playbackState = newPlaybackState
        if newPlaybackState.bundleIdentifier == "com.apple.Music" { Task { await syncMusicModes() } }

        // Fetch favorite state for supported apps asynchronously
        // await fetchFavoriteStateIfSupported()
    }
    
     private func fetchFavoriteStateIfSupported() async {
         let bundleID = playbackState.bundleIdentifier
        
         if bundleID == "com.apple.Music" {
             let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
             guard !runningApps.isEmpty else { return }
             
             let script = """
             tell application "Music"
                 try
                     return favorited of current track
                 on error
                     return false
                 end try
             end tell
             """
             if let result = try? await AppleScriptHelper.execute(script) {
                 var updated = self.playbackState
                 updated.isFavorite = result.booleanValue
                 self.playbackState = updated
             }
         }
     }
    
}

struct NowPlayingUpdate: Codable {
    let payload: NowPlayingPayload
    let diff: Bool?
}

struct NowPlayingPayload: Codable {
    let title: String?
    let artist: String?
    let album: String?
    let duration: Double?
    let elapsedTime: Double?
    let shuffleMode: Int?
    let repeatMode: Int?
    let artworkData: String?
    let timestamp: String?
    let playbackRate: Double?
    let playing: Bool?
    let parentApplicationBundleIdentifier: String?
    let bundleIdentifier: String?
    let volume: Double?
}

actor JSONLinesPipeHandler {
    private static let decoder = JSONDecoder()
    private let pipe: Pipe
    private let fileHandle: FileHandle
    private var buffer = ""
    
    init() {
        self.pipe = Pipe()
        self.fileHandle = pipe.fileHandleForReading
    }
    
    func getPipe() -> Pipe {
        return pipe
    }
    
    func readJSONLines<T: Decodable>(as type: T.Type, onLine: @escaping (T) async -> Void) async {
        do {
            try await self.processLines(as: type) { decodedObject in
                await onLine(decodedObject)
            }
        } catch {
            Log.error("Error processing JSON stream: \(error)")
        }
    }
    
    private func processLines<T: Decodable>(as type: T.Type, onLine: @escaping (T) async -> Void) async throws {
        while true {
            let data = try await readData()
            guard !data.isEmpty else { break }
            
            if let chunk = String(data: data, encoding: .utf8) {
                buffer.append(chunk)
                
                while let range = buffer.range(of: "\n") {
                    let line = String(buffer[..<range.lowerBound])
                    buffer = String(buffer[range.upperBound...])
                    
                    if !line.isEmpty {
                        await processJSONLine(line, as: type, onLine: onLine)
                    }
                }
            }
        }
    }
    
    private func processJSONLine<T: Decodable>(_ line: String, as type: T.Type, onLine: @escaping (T) async -> Void) async {
        guard let data = line.data(using: .utf8) else {
            return
        }
        do {
            let decodedObject = try Self.decoder.decode(T.self, from: data)
            await onLine(decodedObject)
        } catch {
            // Ignore lines that can't be decoded
        }
    }
    
    private func readData() async throws -> Data {
        return try await withCheckedThrowingContinuation { continuation in
            
            fileHandle.readabilityHandler = { handle in
                let data = handle.availableData
                handle.readabilityHandler = nil
                continuation.resume(returning: data)
            }
        }
    }
    
    func close() async {
        do {
            fileHandle.readabilityHandler = nil
            try fileHandle.close()
            try pipe.fileHandleForWriting.close()
        } catch {
            Log.error("Error closing pipe handler: \(error)")
        }
    }
}
