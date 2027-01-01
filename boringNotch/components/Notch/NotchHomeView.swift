//
//  NotchHomeView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-18.
//  Modified by Harsh Vardhan Goswami & Richard Kunkli & Mustafa Ramadan
//

import Combine
import CoreImage
import Defaults
import SwiftUI

// MARK: - Music Player Components

/// The cover from edge to edge at the left of the card, its colours running out behind the title and the controls. With nothing
/// playing it is the track the Player was left on, and one button to go on with it.
struct MusicPlayerView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var musicManager = MusicManager.shared
    @ObservedObject private var own = HomeNowPlaying.shared
    @Default(.lightingEffect) private var lightingEffect
    let albumArtNamespace: Namespace.ID

    private var isIdle: Bool { !own.isActive && musicManager.hasNothing }
    private var art: NSImage { own.isActive || isIdle ? own.artwork : musicManager.albumArt }

    var body: some View {
        GeometryReader { geo in
            if isIdle, own.leftOn == nil {
                VStack(spacing: 6) {
                    Image(systemName: "music.note").font(.system(size: 20, weight: .light))
                    Text("Not Playing").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    AlbumArtView(vm: vm, isIdle: isIdle, albumArtNamespace: albumArtNamespace)
                        .frame(width: geo.size.height, height: geo.size.height)
                    Group {
                        if isIdle, let item = own.leftOn { ResumeView(item: item) }
                        else { MusicControlsView().drawingGroup().compositingGroup() }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background { if lightingEffect { CoverGlow(art: art) } }
            }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(NotchCardEdge())
    }
}

/// The cover's colours behind the card, strongest beside it. Blurred once for each cover and kept as a small picture: a live blur was
/// worked out anew for every frame of the progress bar above it. The darkening is part of the picture: as a second layer it was rounded
/// separately, and a light cover shone through at the card's corners.
private struct CoverGlow: View {
    let art: NSImage
    @State private var picture: CGImage?

    var body: some View {
        Color.clear
            .overlay { if let picture { Image(decorative: picture, scale: 1).resizable().interpolation(.high).scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.3), value: picture == nil)
            .task(id: ObjectIdentifier(art)) {
                guard let cover = art.cgImage(forProposedRect: nil, context: nil, hints: nil) else { picture = nil; return }
                let made = await Task.detached(priority: .userInitiated) { Self.blurred(cover) }.value
                if !Task.isCancelled { picture = made }
            }
    }

    private nonisolated static func blurred(_ cover: CGImage) -> CGImage? {
        let scale = 160 / CGFloat(max(cover.width, cover.height, 1))
        let small = CIImage(cgImage: cover).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let soft = small.clampedToExtent().applyingGaussianBlur(sigma: 26).cropped(to: small.extent)
        guard let light = CIContext().createCGImage(soft, from: small.extent), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: light.width, height: light.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let shade = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45),
                                                                  CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.88)] as CFArray, locations: nil)
        else { return nil }
        context.draw(light, in: CGRect(x: 0, y: 0, width: light.width, height: light.height))
        context.drawLinearGradient(shade, start: .zero, end: CGPoint(x: light.width, y: 0), options: [])
        return context.makeImage()
    }
}

/// What the Player was left on, and where.
private struct ResumeView: View {
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Last played").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).padding(.bottom, 5)
            Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
            if !item.artist.isEmpty { Text(item.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 2) }
            Spacer(minLength: 6)
            HStack {
                Button { HomeNowPlaying.shared.goOn() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill").font(.system(size: 9))
                        Text("Continue playing").font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Capsule().fill(Color.white.opacity(0.92))).foregroundStyle(Color.black)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                if item.duration > 0 {
                    Text(verbatim: "\(PlayerFormat.clock(item.resumePosition)) / \(PlayerFormat.clock(item.duration))")
                        .font(.notchNumber(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Cover art drawn in a square without distorting it. Square art fills the square; any other shape (a YouTube thumbnail, a video
/// frame) fills it too, cropped in the middle. Both sit in the same slot, in the same place.
struct SquareArtwork: View {
    let image: NSImage

    private var isSquare: Bool {
        guard image.size.width > 0, image.size.height > 0 else { return true }
        return abs(image.size.width / image.size.height - 1) < 0.04
    }

    var body: some View {
        if isSquare {
            Image(nsImage: image).resizable().aspectRatio(1, contentMode: .fit)
        } else {
            // A video's picture (a YouTube thumbnail, a frame) fills the whole square, cropped in the middle, as a playing video in the
            // Player's mini bar does: shown whole, it left a small patch with bars above and below.
            // The square comes first and the picture is laid over it: a picture scaled to fill is bigger than the square it is given
            // in one direction, and used on its own it would make the view itself a rectangle.
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { Image(nsImage: image).resizable().scaledToFill() }
                .clipped()
        }
    }
}

struct AlbumArtView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject private var own = HomeNowPlaying.shared
    @ObservedObject var vm: BoringViewModel
    var isIdle = false
    let albumArtNamespace: Namespace.ID

    /// Cove's own Player when it has a track loaded (or is what was played last), otherwise whatever the system reports.
    private var isOwn: Bool { own.isActive || isIdle }
    private var art: NSImage { isOwn ? own.artwork : musicManager.albumArt }
    private var isPlaying: Bool { own.isActive ? own.isPlaying : musicManager.isPlaying }
    private let shape = UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10, style: .continuous)

    var body: some View {
        Button {
            if isOwn {
                AppModules.present(moduleID: PlayerModule.moduleID)   // the Player is in this notch: go to its tab
            } else {
                AppDelegate.current?.closeNotchEverywhere()
                musicManager.openMusicApp()
            }
        } label: {
            SquareArtwork(image: art)
                .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                .opacity(isPlaying || isIdle ? 1 : 0.65)
                .background(Color.black)   // behind, not over: a dark layer on top lets a light cover show at the rounded corners
                .clipShape(shape)
                .overlay(alignment: .bottomTrailing) { appIcon }
        }
        .buttonStyle(PlainButtonStyle())
        .animation(.easeOut(duration: 0.25), value: isPlaying)
    }

    @ViewBuilder
    private var appIcon: some View {
        // The app the music comes from. Nothing is drawn when that app is unknown: the system's blank application icon is not it.
        if vm.notchState == .open, !isOwn, !musicManager.usingAppIconForArtwork,
           let source = musicManager.bundleIdentifier, !source.isEmpty, NSWorkspace.shared.urlForApplication(withBundleIdentifier: source) != nil {
            AppIcon(for: source).resizable().aspectRatio(contentMode: .fill).frame(width: 24, height: 24).padding(6)
                .transition(.opacity)
        }
    }
}

struct MusicControlsView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject private var own = HomeNowPlaying.shared
        @EnvironmentObject var vm: BoringViewModel
    @State private var sliderValue: Double = 0
    @State private var dragging: Bool = false
    @State private var lastDragged: Date = .distantPast
    @Default(.musicControlSlots) private var slotConfig
    @Default(.musicControlSlotLimit) private var slotLimit

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            songInfoAndSlider
            slotToolbar
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var songInfoAndSlider: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 4) {
                songInfo(width: geo.size.width)
                musicSlider
            }
        }
    }

    private func songInfo(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MarqueeText(
                own.isActive ? .constant(own.title) : $musicManager.songTitle, font: .system(size: 12, weight: .semibold), nsFont: .callout, textColor: .white,
                frameWidth: width)
            MarqueeText(
                own.isActive ? .constant(own.artist) : $musicManager.artistName,
                font: .system(size: 11),
                nsFont: .subheadline,
                textColor: Defaults[.playerColorTinting] && !own.isActive
                    ? Color(nsColor: musicManager.avgColor)
                        .ensureMinimumBrightness(factor: 0.6) : .gray,
                frameWidth: width
            )
            if Defaults[.enableLyrics] && !own.isActive {
                TimelineView(.animation(minimumInterval: 0.25)) { timeline in
                    let currentElapsed: Double = {
                        guard musicManager.isPlaying else { return musicManager.elapsedTime }
                        let delta = timeline.date.timeIntervalSince(musicManager.timestampDate)
                        let progressed = musicManager.elapsedTime + (delta * musicManager.playbackRate)
                        return min(max(progressed, 0), musicManager.songDuration)
                    }()
                    let line: String = {
                        if musicManager.isFetchingLyrics { return String(localized: "Loading lyrics…") }
                        if !musicManager.syncedLyrics.isEmpty {
                            return musicManager.lyricLine(at: currentElapsed)
                        }
                        let trimmed = musicManager.currentLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
                        return trimmed.isEmpty ? String(localized: "No lyrics found") : trimmed.replacingOccurrences(of: "\n", with: " ")
                    }()
                    let isPersian = line.unicodeScalars.contains { scalar in
                        let v = scalar.value
                        return v >= 0x0600 && v <= 0x06FF
                    }
                    MarqueeText(
                        .constant(line),
                        font: .subheadline,
                        nsFont: .subheadline,
                        textColor: musicManager.isFetchingLyrics ? .gray.opacity(0.7) : .gray,
                        frameWidth: width
                    )
                    .font(isPersian ? .custom("Vazirmatn-Regular", size: NSFont.preferredFont(forTextStyle: .subheadline).pointSize) : .subheadline)
                    .lineLimit(1)
                    .opacity(musicManager.isPlaying ? 1 : 0)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var musicSlider: some View {
        TimelineView(.animation(minimumInterval: own.isActive ? (own.isPlaying ? 0.1 : 0.5) : (musicManager.playbackRate > 0 ? 0.1 : nil))) { timeline in
            MusicSliderView(
                sliderValue: $sliderValue,
                duration: own.isActive ? .constant(own.duration) : $musicManager.songDuration,
                lastDragged: $lastDragged,
                color: own.isActive ? .effectiveAccent : musicManager.avgColor,
                dragging: $dragging,
                currentDate: timeline.date,
                timestampDate: own.isActive ? timeline.date : musicManager.timestampDate,
                elapsedTime: own.isActive ? own.position : musicManager.elapsedTime,
                playbackRate: own.isActive ? 1 : musicManager.playbackRate,
                isPlaying: own.isActive ? own.isPlaying : musicManager.isPlaying,
                onValueChange: { newValue in
                    if own.isActive { own.seek(to: newValue) } else { MusicManager.shared.seek(to: newValue) }
                },
                position: { date in own.isActive ? own.position : MusicManager.shared.estimatedPlaybackPosition(at: date) }
            )
            .padding(.top, 5)
            .frame(height: 36)
        }
    }

    private var slotToolbar: some View {
        let slots = activeSlots
        return HStack(spacing: 6) {
            ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                slotView(for: slot)
                    .frame(alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var activeSlots: [MusicControlButton] {
        let sanitizedLimit = min(
            max(slotLimit, MusicControlButton.minSlotCount),
            MusicControlButton.maxSlotCount
        )
        let padded = slotConfig.padded(to: sanitizedLimit, filler: .none)
        let result = Array(padded.prefix(sanitizedLimit))
        return result
    }

    @ViewBuilder
    private func slotView(for slot: MusicControlButton) -> some View {
        switch slot {
        case .shuffle:
            HoverButton(icon: "shuffle", isOn: own.isActive ? own.isShuffled : musicManager.isShuffled, scale: .medium) {
                if own.isActive { own.toggleShuffle() } else { MusicManager.shared.toggleShuffle() }
            }
        case .previous:
            HoverButton(icon: "backward.fill", scale: .medium) {
                if own.isActive { own.previous() } else { MusicManager.shared.previousTrack() }
            }
        case .playPause:
            HoverButton(icon: (own.isActive ? own.isPlaying : musicManager.isPlaying) ? "pause.fill" : "play.fill", scale: .large) {
                if own.isActive { own.togglePlay() } else { MusicManager.shared.togglePlay() }
            }
        case .next:
            HoverButton(icon: "forward.fill", scale: .medium) {
                if own.isActive { own.next() } else { MusicManager.shared.nextTrack() }
            }
        case .repeatMode:
            HoverButton(icon: repeatIcon, isOn: isRepeating, scale: .medium) {
                if own.isActive { own.cycleRepeat() } else { MusicManager.shared.toggleRepeat() }
            }
        case .volume:
            VolumeControlView()
        case .favorite:
            if own.isActive {
                HoverButton(icon: "heart", scale: .medium) {}.disabled(true).opacity(0.35)   // a library file has no favourite state
            } else {
                FavoriteControlButton()
            }
        case .goBackward:
            HoverButton(icon: "gobackward.15", scale: .medium) {
                if own.isActive { own.skip(seconds: -15) } else { MusicManager.shared.skip(seconds: -15) }
            }
        case .goForward:
            HoverButton(icon: "goforward.15", scale: .medium) {
                if own.isActive { own.skip(seconds: 15) } else { MusicManager.shared.skip(seconds: 15) }
            }
        case .none:
            Color.clear.frame(height: 1)
        }
    }

    private var repeatIcon: String {
        if own.isActive { return own.repeatMode == .one ? "repeat.1" : "repeat" }
        switch musicManager.repeatMode {
        case .off:
            return "repeat"
        case .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var isRepeating: Bool { own.isActive ? own.repeatMode != .off : musicManager.repeatMode != .off }
}

struct FavoriteControlButton: View {
    @ObservedObject var musicManager = MusicManager.shared

    var body: some View {
        HoverButton(icon: iconName, iconColor: iconColor, scale: .medium) {
            MusicManager.shared.toggleFavoriteTrack()
        }
        .disabled(!musicManager.canFavoriteTrack)
        .opacity(musicManager.canFavoriteTrack ? 1 : 0.35)
    }

    private var iconName: String {
        musicManager.isFavoriteTrack ? "heart.fill" : "heart"
    }

    private var iconColor: Color {
        musicManager.isFavoriteTrack ? SystemHue.memory.color : .primary
    }
}

private extension Array where Element == MusicControlButton {
    func padded(to length: Int, filler: MusicControlButton) -> [MusicControlButton] {
        if count >= length { return self }
        return self + Array(repeating: filler, count: length - count)
    }
}

// MARK: - Volume Control View

struct VolumeControlView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @State private var volumeSliderValue: Double = 0.5
    @State private var dragging: Bool = false
    @State private var showVolumeSlider: Bool = false
    @State private var lastVolumeUpdateTime: Date = Date.distantPast
    private let volumeUpdateThrottle: TimeInterval = 0.1
    
    var body: some View {
        HStack(spacing: 4) {
            Button(action: {
                if musicManager.volumeControlSupported {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        showVolumeSlider.toggle()
                    }
                }
            }) {
                Image(systemName: volumeIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(musicManager.volumeControlSupported ? .white : .gray)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!musicManager.volumeControlSupported)
            .frame(width: 24)

            if showVolumeSlider && musicManager.volumeControlSupported {
                CustomSlider(
                    value: $volumeSliderValue,
                    range: 0.0...1.0,
                    color: .white,
                    dragging: $dragging,
                    lastDragged: .constant(Date.distantPast),
                    onValueChange: { newValue in
                        MusicManager.shared.setVolume(to: newValue)
                    },
                    onDragChange: { newValue in
                        let now = Date()
                        if now.timeIntervalSince(lastVolumeUpdateTime) > volumeUpdateThrottle {
                            MusicManager.shared.setVolume(to: newValue)
                            lastVolumeUpdateTime = now
                        }
                    }
                )
                .frame(width: 48, height: 8)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .clipped()
        .onReceive(musicManager.$volume) { volume in
            if !dragging {
                volumeSliderValue = volume
            }
        }
        .onReceive(musicManager.$volumeControlSupported) { supported in
            if !supported {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showVolumeSlider = false
                }
            }
        }
        .onChange(of: showVolumeSlider) { _, isShowing in
            if isShowing {
                // Sync volume from app when slider appears
                Task {
                    await MusicManager.shared.syncVolumeFromActiveApp()
                }
            }
        }
        .onDisappear {
            // volumeUpdateTask?.cancel() // No longer needed
        }
    }
    
    
    private var volumeIcon: String {
        if !musicManager.volumeControlSupported {
            return "speaker.slash"
        } else if volumeSliderValue == 0 {
            return "speaker.slash.fill"
        } else if volumeSliderValue < 0.33 {
            return "speaker.1.fill"
        } else if volumeSliderValue < 0.66 {
            return "speaker.2.fill"
        } else {
            return "speaker.3.fill"
        }
    }
}

// MARK: - Main View

struct NotchHomeView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    let albumArtNamespace: Namespace.ID
    private static let cardHeight: CGFloat = 138

    var body: some View {
        Group {
            if !coordinator.firstLaunch {
                mainContent
            }
        }
        // simplified: use a straightforward opacity transition
        .transition(.opacity)
    }

    private var mainContent: some View {
        HStack(alignment: .top, spacing: 8) {
            MusicPlayerView(albumArtNamespace: albumArtNamespace)

            if Defaults[.showCalendar] {
                CalendarView()
                    .frame(width: 228)
                    .onHover { isHovering in
                        vm.isHoveringCalendar = isHovering
                    }
                    .environmentObject(vm)
                    .transition(.opacity)
            }
        }
        .frame(height: Self.cardHeight)
        .padding(.horizontal, 4)
        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
        .blur(radius: vm.notchState == .closed ? 30 : 0)
    }
}

struct MusicSliderView: View {
    @Binding var sliderValue: Double
    @Binding var duration: Double
    @Binding var lastDragged: Date
    var color: NSColor
    @Binding var dragging: Bool
    let currentDate: Date
    let timestampDate: Date
    let elapsedTime: Double
    let playbackRate: Double
    let isPlaying: Bool
    var onValueChange: (Double) -> Void
    /// Where the track is at `date`. The system's estimate unless the Home card is showing Cove's own Player.
    var position: (Date) -> Double = { MusicManager.shared.estimatedPlaybackPosition(at: $0) }


    var body: some View {
        VStack {
            CustomSlider(
                value: $sliderValue,
                range: 0...duration,
                color: Defaults[.sliderColor] == SliderColorEnum.albumArt
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.8)
                    : Defaults[.sliderColor] == SliderColorEnum.accent ? .effectiveAccent : .white,
                dragging: $dragging,
                lastDragged: $lastDragged,
                onValueChange: onValueChange
            )
            .frame(height: 10, alignment: .center)

            HStack {
                Text(timeString(from: sliderValue))
                Spacer()
                Text(timeString(from: duration))
            }
            .fontWeight(.medium)
            .foregroundColor(
                Defaults[.playerColorTinting]
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.6) : .gray
            )
            .font(.caption)
        }
        .onChange(of: currentDate) {
           guard !dragging, timestampDate.timeIntervalSince(lastDragged) > -1 else { return }
            sliderValue = position(currentDate)
        }
    }

    func timeString(from seconds: Double) -> String {
        let totalMinutes = Int(seconds) / 60
        let remainingSeconds = Int(seconds) % 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        } else {
            return String(format: "%d:%02d", minutes, remainingSeconds)
        }
    }
}

struct CustomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var color: Color = .white
    @Binding var dragging: Bool
    @Binding var lastDragged: Date
    var onValueChange: ((Double) -> Void)?
    var onDragChange: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = CGFloat(dragging ? 9 : 5)
            let rangeSpan = range.upperBound - range.lowerBound

            let progress = rangeSpan == .zero ? 0 : (value - range.lowerBound) / rangeSpan
            let filledTrackWidth = min(max(progress, 0), 1) * width

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                    .frame(height: height)

                Rectangle()
                    .fill(color)
                    .frame(width: filledTrackWidth, height: height)
            }
            .cornerRadius(height / 2)
            .frame(height: 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        withAnimation {
                            dragging = true
                        }
                        let newValue = range.lowerBound + Double(gesture.location.x / width) * rangeSpan
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                        onDragChange?(value)
                    }
                    .onEnded { _ in
                        onValueChange?(value)
                        dragging = false
                        lastDragged = Date()
                    }
            )
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dragging)
        }
    }
}
