//
//  HomeNowPlaying.swift
//  boringNotch
//
//  What the Home card shows while Cove's own Player has a track loaded and no other app has started playing since. The system's now-playing report leaves the Player out on
//  purpose (its mini bar already stands in for the music live activity beside the closed notch), so the card reads the Player
//  directly instead. Only what changes rarely is published here; the playing position is read straight from the engine.
//

import AppKit
import Combine

@MainActor
final class HomeNowPlaying: ObservableObject {
    static let shared = HomeNowPlaying()

    /// The card shows the Player instead of the system's report: it has a track loaded (playing, paused or still loading)
    /// and nothing else has started playing since it last did.
    @Published private(set) var isActive = false
    @Published private(set) var isPlaying = false
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork = HomeNowPlaying.placeholder
    @Published private(set) var isShuffled = false
    @Published private(set) var repeatMode: PlayQueue<UUID>.RepeatMode = .off

    /// The track the Player was left on, while it has none loaded.
    @Published private(set) var leftOn: MediaItem?

    private static let placeholder: NSImage = {
        let size = NSSize(width: 256, height: 256)
        return NSImage(size: size, flipped: false) { rect in
            NSColor(white: 1, alpha: 0.12).setFill()
            rect.fill()
            if let symbol = NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 96, weight: .regular)) {
                let tinted = symbol.copy() as! NSImage
                tinted.lockFocus()
                NSColor(white: 1, alpha: 0.8).set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                tinted.draw(in: NSRect(x: (size.width - tinted.size.width) / 2, y: (size.height - tinted.size.height) / 2,
                                       width: tinted.size.width, height: tinted.size.height))
            }
            return true
        }
    }()

    private var cancellables = Set<AnyCancellable>()
    /// Another app started playing after the Player did; the Player starting again takes the card back.
    private var isSuperseded = false

    private init() {
        let engine = PlayerEngine.shared
        Publishers.CombineLatest4(engine.$current, engine.$state, engine.$isShuffled, engine.$repeatMode)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] item, state, shuffled, repeatMode in
                MainActor.assumeIsolated { self?.update(item: item, state: state, shuffled: shuffled, repeatMode: repeatMode) }
            }
            .store(in: &cancellables)

        let music = MusicManager.shared
        isSuperseded = music.isPlaying && engine.state != .playing
        music.$isPlaying
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSuperseded = true
                    self?.isActive = false
                }
            }
            .store(in: &cancellables)
    }

    private func update(item: MediaItem?, state: PlayerState, shuffled: Bool, repeatMode: PlayQueue<UUID>.RepeatMode) {
        let live: Bool
        switch state {
        case .loading, .playing, .paused: live = item != nil
        case .stopped, .failed: live = false
        }
        if state == .playing, !isPlaying { isSuperseded = false }
        isActive = live && !isSuperseded
        isPlaying = state == .playing
        isShuffled = shuffled
        self.repeatMode = repeatMode
        leftOn = state == .stopped ? item : nil
        guard live, let item else {
            title = ""
            artist = ""
            if let leftOn { artwork = PlayerLibrary.shared.artwork(for: leftOn) ?? Self.placeholder }
            return
        }
        title = item.title
        artist = item.artist
        artwork = PlayerLibrary.shared.artwork(for: item) ?? Self.placeholder
    }

    // MARK: Position and controls (straight to the engine)

    var position: TimeInterval { PlayerEngine.shared.time }
    var duration: TimeInterval { PlayerEngine.shared.duration }

    /// Plays the track the Player was left on from where it stopped; a video goes where videos are shown.
    func goOn() {
        let isVideo = leftOn?.kind == .video
        _ = PlayerUI.shared   // decides where the track is shown
        PlayerEngine.shared.togglePlayPause()
        if isVideo { AppModules.present(moduleID: PlayerModule.moduleID) }
    }

    func togglePlay() { PlayerEngine.shared.togglePlayPause() }
    func next() { PlayerEngine.shared.next() }
    func previous() { PlayerEngine.shared.previous() }
    func seek(to seconds: TimeInterval) { PlayerEngine.shared.seek(to: seconds) }
    func skip(seconds: TimeInterval) { PlayerEngine.shared.skip(by: seconds) }
    func toggleShuffle() { PlayerEngine.shared.toggleShuffle() }
    func cycleRepeat() { PlayerEngine.shared.cycleRepeat() }
}
