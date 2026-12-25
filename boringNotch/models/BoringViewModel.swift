//
//  BoringViewModel.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Combine
import Defaults
import NotchKit
import SwiftUI

#if DEBUG
/// Debug builds: with COVE_SNAPSHOT_DIR set, who opened or closed the notch is appended to a file.
func traceNotch(_ event: String) {
    guard let dir = ProcessInfo.processInfo.environment["COVE_SNAPSHOT_DIR"] else { return }
    let text = "== \(event) @ \(Date().timeIntervalSince1970)\n" + Thread.callStackSymbols.dropFirst(2).prefix(14).joined(separator: "\n") + "\n"
    let url = URL(fileURLWithPath: dir + "/trace.txt")
    if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(text.utf8)); try? handle.close() }
    else { try? text.write(to: url, atomically: true, encoding: .utf8) }
}
#endif

class BoringViewModel: NSObject, ObservableObject {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var detector = FullscreenMediaDetector.shared

    let animationLibrary: BoringAnimations = .init()
    let animation: Animation?

    @Published var contentType: ContentType = .normal
    @Published private(set) var notchState: NotchState = .closed

    @Published var dragDetectorTargeting: Bool = false
    @Published var generalDropTargeting: Bool = false
    /// The AirDrop zone beside the shelf, set by that view while it is on screen, so a drop onto it can be routed there.
    weak var airDropZoneView: NSView?
    var airDropHandler: (([NSItemProvider]) -> Void)?
    @Published var dropZoneTargeting: Bool = false
    @Published var dropEvent: Bool = false
    @Published var anyDropZoneTargeting: Bool = false
    var cancellables: Set<AnyCancellable> = []
    
    @Published var hideOnClosed: Bool = true

    @Published var edgeAutoOpenActive: Bool = false
    @Published var isHoveringCalendar: Bool = false
    @Published var isBatteryPopoverActive: Bool = false
    /// Opened intentionally by click or shortcut, so moving the pointer away won't auto-close it.
    @Published var isPinnedOpen: Bool = false

    @Published var screenUUID: String?

    @Published var notchSize: CGSize = getClosedNotchSize()
    @Published var closedNotchSize: CGSize = getClosedNotchSize()
    
    
    deinit {
        destroy()
    }

    func destroy() {
        cancellables.forEach { $0.cancel() }
        cancellables.removeAll()
    }

    init(screenUUID: String? = nil) {
        animation = animationLibrary.animation

        super.init()
        
        self.screenUUID = screenUUID
        notchSize = getClosedNotchSize(screenUUID: screenUUID)
        closedNotchSize = notchSize

        // A module can ask for more room (games); follow tab switches and module changes while open.
        AppModules.registry.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshOpenSize() } }
            .store(in: &cancellables)

        Publishers.CombineLatest3($dropZoneTargeting, $dragDetectorTargeting, $generalDropTargeting)
            .map { shelf, drag, general in
                shelf || drag || general
            }
            .assign(to: \.anyDropZoneTargeting, on: self)
            .store(in: &cancellables)
        
        setupDetectorObserver()
    }
    
    private func setupDetectorObserver() {
        // Publisher for the user’s fullscreen detection setting
        let enabledPublisher = Defaults
            .publisher(.hideNotchOption)
            .map(\.newValue)
            .map { $0 != .never }
            .removeDuplicates()

        // Publisher for the current screen UUID (non-nil, distinct)
        let screenPublisher = $screenUUID
            .compactMap { $0 }
            .removeDuplicates()

        // Publisher for fullscreen status dictionary
        let fullscreenStatusPublisher = detector.$fullscreenStatus
            .removeDuplicates()

        // Combine all three: screen UUID, fullscreen status, and enabled setting
        Publishers.CombineLatest3(screenPublisher, fullscreenStatusPublisher, enabledPublisher)
            .map { screenUUID, fullscreenStatus, enabled in
                let isFullscreen = fullscreenStatus[screenUUID] ?? false
                return enabled && isFullscreen
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] shouldHide in
                withAnimation(.smooth) {
                    self?.hideOnClosed = shouldHide
                }
            }
            .store(in: &cancellables)
    }

    // Computed property for effective notch height
    var effectiveClosedNotchHeight: CGFloat {
        let currentScreen = screenUUID.flatMap { NSScreen.screen(withUUID: $0) }
        let noNotchAndFullscreen = hideOnClosed && (currentScreen?.safeAreaInsets.top ?? 0 <= 0 || currentScreen == nil)
        return noNotchAndFullscreen ? 0 : closedNotchSize.height
    }

    var chinHeight: CGFloat {
        if !Defaults[.hideTitleBar] {
            return 0
        }

        guard let currentScreen = screenUUID.flatMap({ NSScreen.screen(withUUID: $0) }) else {
            return 0
        }

        if notchState == .open { return 0 }

        let menuBarHeight = currentScreen.frame.maxY - currentScreen.visibleFrame.maxY
        let currentHeight = effectiveClosedNotchHeight

        if currentHeight == 0 { return 0 }

        return max(0, menuBarHeight - currentHeight)
    }

    
    func isMouseHovering(position: NSPoint = NSEvent.mouseLocation) -> Bool {
        let screenFrame = getScreenFrame(screenUUID)
        if let frame = screenFrame {
            
            let baseY = frame.maxY - notchSize.height
            let baseX = frame.midX - notchSize.width / 2
            
            return position.y >= baseY && position.x >= baseX && position.x <= baseX + notchSize.width
        }
        
        return false
    }

    private func isPointerOnClosedAccessoryWing() -> Bool {
        guard let frame = getScreenFrame(screenUUID) else { return false }
        let x = NSEvent.mouseLocation.x
        let halfCore = max(0, closedNotchSize.width / 2 - 12)
        return abs(x - frame.midX) > halfCore
    }

    /// How long a closed notch remembers its page before the next opening starts on Home again.
    private static var rememberedTabLifetime: TimeInterval { TimeInterval(max(1, Defaults[.rememberedTabMinutes]) * 60) }
    private var homeResetTask: Task<Void, Never>?
    /// When this notch last closed: an opening long after it starts on Home even if the reset timer gave up.
    private var lastClosedAt: Date?

    func open(pinned: Bool = false) {
        homeResetTask?.cancel()
        #if DEBUG
        traceNotch("open")
        #endif
        if pinned {
            isPinnedOpen = true
        }
        // Only jump from Home to Player/Agents when the pointer opens from the accessory wing
        // (or an agent actively needs input), so hovering the center notch preserves Home.
        // Idle agent sessions do not count: nobody checks on agents that have nothing to say, so Home stays the resting page.
        let onWing = isPointerOnClosedAccessoryWing()
        // Only a page left over from before the last closing is dropped: one set since then (an agent's card, a drag onto the
        // notch) is what this opening is for.
        let pageIsLeftOver = lastClosedAt.map { coordinator.pageSetAt <= $0 } ?? false
        if notchState == .closed, pageIsLeftOver, coordinator.currentView != .home,
           NotchKeyboard.rememberedPageExpired(closedFor: lastClosedAt.map { Date().timeIntervalSince($0) },
                                               lifetime: Self.rememberedTabLifetime,
                                               anyNotchOpen: AppDelegate.current?.isAnyNotchOpen ?? false)
        {
            coordinator.currentView = .home
        }
        // With no agent working or waiting, the Agents tab has nothing to say: whatever left it there (a completion card, a
        // remembered page), the opening starts on Home.
        if notchState == .closed, pageIsLeftOver, coordinator.currentView.id == AppModules.agents.id, AppModules.agents.attention == .none {
            coordinator.currentView = .home
        }
        // A screenshot just landed on the shelf: opening the notch means "take it", so go to the Shelf first, from any page
        // unless an agent is waiting for an answer.
        // While recording, the notch is opened to see to the recording; a page set since the last closing (a drag, an agent's
        // card) still comes first, and so does an agent waiting for an answer.
        if notchState == .closed, RecorderController.shared.isRunning, lastClosedAt == nil || pageIsLeftOver,
           AppModules.agents.attention != .needsInput,
           !AppModules.registry.disabledIDs.contains(RecorderModule.moduleID)
        {
            coordinator.currentView = NotchViews(id: RecorderModule.moduleID)
        } else if notchState == .closed, AppModules.agents.attention != .needsInput,
           !AppModules.registry.disabledIDs.contains(NotchViews.shelf.id),
           ScreenshotShelfWatcher.shared.consumeFreshScreenshot()
        {
            coordinator.currentView = .shelf
        } else if notchState == .closed, coordinator.currentView == .home,
           onWing, PlayerMiniState.shared.visible, !AppModules.agents.isCompactBarBusy
        {
            coordinator.currentView = NotchViews(id: PlayerModule.moduleID)
        } else if notchState == .closed, coordinator.currentView == .home,
           ((onWing && AppModules.agents.isCompactBarBusy) || AppModules.agents.attention == .needsInput),
           AppModules.agentBarShown(
               musicActive: MusicManager.shared.isPlaying || !MusicManager.shared.isPlayerIdle,
               musicLiveActivityEnabled: coordinator.musicLiveActivityEnabled)
        {
            coordinator.currentView = NotchViews(id: AppModules.agents.id)
        }
        if notchState == .closed { AppModules.notchOpened() }
        self.notchSize = AppModules.openSize()
        self.notchState = .open
        
        // Force music information update when notch is opened
        MusicManager.shared.forceUpdate()
    }

    private func refreshOpenSize() {
        guard notchState == .open else { return }
        let target = AppModules.openSize()
        guard target != notchSize else { return }
        withAnimation(animation) { notchSize = target }
    }

    func close() {
        #if DEBUG
        traceNotch("close")
        #endif
        // Do not close while a share picker or sharing service is active
        if SharingStateManager.shared.preventNotchClose {
            return
        }
        if notchState == .open {
            lastClosedAt = Date()
            AppModules.notchClosed()
            AppDelegate.current?.resignNotchKeyInput(for: screenUUID)
        }
        self.notchSize = getClosedNotchSize(screenUUID: self.screenUUID)
        self.closedNotchSize = self.notchSize
        self.notchState = .closed
        self.isBatteryPopoverActive = false
        self.isPinnedOpen = false
        self.coordinator.sneakPeek.show = false
        self.edgeAutoOpenActive = false

        // With "Remember last tab" the page stays for a while (a quick reopen finds it where it was); after that, and at once
        // without the setting, the next opening starts on Home. Files in the shelf do not decide the page.
        homeResetTask?.cancel()
        if NotchKeyboard.remembersPageOnClose(rememberEnabled: coordinator.openLastTabByDefault,
                                              isShelfPage: coordinator.currentView == .shelf,
                                              shelfIsEmpty: ShelfStateViewModel.shared.isEmpty,
                                              pageChosenByApp: AppModules.consumePageChosenByApp(currentID: coordinator.currentView.id)) {
            homeResetTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.rememberedTabLifetime))
                guard !Task.isCancelled, let self, self.notchState == .closed,
                      NotchKeyboard.shouldResetToHome(rememberEnabled: self.coordinator.openLastTabByDefault,
                                                      anyNotchOpen: AppDelegate.current?.isAnyNotchOpen ?? false) else { return }
                self.coordinator.currentView = .home
            }
        } else {
            coordinator.currentView = .home
        }
    }

    func closeHello() {
        Task { @MainActor in
            withAnimation(animationLibrary.animation) {
                coordinator.helloAnimationRunning = false
                close()
            }
        }
    }
}
