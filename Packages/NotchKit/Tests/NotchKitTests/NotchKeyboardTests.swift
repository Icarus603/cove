import Testing
@testable import NotchKit

private func resolve(
    _ keyCode: UInt16, _ characters: String? = nil, _ modifiers: KeyModifiers = [], isRepeat: Bool = false,
    _ context: NotchKeyContext
) -> NotchKeyResolution {
    NotchKeyboard.resolve(keyCode: keyCode, characters: characters, modifiers: modifiers, isRepeat: isRepeat, context: context)
}

private func player(_ command: PlayerKeyCommand) -> NotchKeyResolution { .perform(.player(command)) }

private let home = NotchKeyContext(tabCount: 4, currentTabIndex: 0)
private let playing = NotchKeyContext(tabCount: 4, currentTabIndex: 2, isPlayerTab: true, hasCurrentMedia: true)
private let emptyPlayer = NotchKeyContext(tabCount: 4, currentTabIndex: 2, isPlayerTab: true)

struct EscapeTests {
    @Test func closesTheNotch() {
        #expect(resolve(53, nil, [], home) == .perform(.closeNotch))
        #expect(resolve(53, nil, [], playing) == .perform(.closeNotch))
    }

    @Test func leavesEscapeToAFullScreenVideo() {
        var context = playing
        context.isPlayerFullScreen = true
        #expect(resolve(53, nil, [], context) == .passThrough)
    }

    @Test func ignoresEscapeWithModifiers() {
        #expect(resolve(53, nil, .shift, home) == .passThrough)
        #expect(resolve(53, nil, .command, home) == .passThrough)
    }
}

struct TabKeyTests {
    @Test func commandDigitSelectsThatTab() {
        #expect(resolve(18, "1", .command, home) == .perform(.selectTab(0)))
        #expect(resolve(21, "4", .command, home) == .perform(.selectTab(3)))
    }

    @Test func digitBeyondTheTabsIsNotHandled() {
        #expect(resolve(25, "9", .command, home) == .passThrough)
        #expect(resolve(29, "0", .command, home) == .passThrough)
    }

    @Test func commandZeroSelectsTheTenthTab() {
        let ten = NotchKeyContext(tabCount: 10, currentTabIndex: 0)
        #expect(resolve(25, "9", .command, ten) == .perform(.selectTab(8)))
        #expect(resolve(29, "0", .command, ten) == .perform(.selectTab(9)))
        #expect(resolve(29, "0", .command, NotchKeyContext(tabCount: 9, currentTabIndex: 0)) == .passThrough)
    }

    @Test func digitWithoutCommandIsNotHandled() {
        #expect(resolve(18, "1", [], home) == .passThrough)
        #expect(resolve(18, "1", [.command, .shift], home) == .passThrough)
    }

    @Test func bracketsWrapAround() {
        let last = NotchKeyContext(tabCount: 4, currentTabIndex: 3)
        #expect(resolve(30, "]", .command, last) == .perform(.selectTab(0)))
        #expect(resolve(33, "[", .command, home) == .perform(.selectTab(3)))
        #expect(resolve(30, "]", .command, home) == .perform(.selectTab(1)))
    }

    @Test func bracketsStartFromTheFirstTabWhenTheCurrentOneIsHidden() {
        let hidden = NotchKeyContext(tabCount: 4, currentTabIndex: nil)
        #expect(resolve(30, "]", .command, hidden) == .perform(.selectTab(1)))
    }

    @Test func noTabsMeansNothingToDo() {
        let none = NotchKeyContext(tabCount: 0)
        #expect(resolve(30, "]", .command, none) == .passThrough)
        #expect(resolve(18, "1", .command, none) == .passThrough)
    }
}

struct HomeKeyTests {
    private let onHome = NotchKeyContext(tabCount: 4, currentTabIndex: 0, isHomeTab: true)

    @Test func spaceTogglesTheMusicOnHome() {
        #expect(resolve(49, " ", [], onHome) == player(.toggleHomeMusic))
    }

    @Test func aHeldSpaceDoesNothingOnHome() {
        #expect(resolve(49, " ", isRepeat: true, onHome) == player(.none))
    }

    @Test func spaceWithAModifierPassesThroughOnHome() {
        #expect(resolve(49, " ", .command, onHome) == .passThrough)
    }

    @Test func otherKeysPassThroughOnHome() {
        #expect(resolve(0, "m", [], onHome) == .passThrough)
    }
}

struct PlayerKeyTests {
    @Test func playerKeysOnlyWorkOnThePlayerTab() {
        #expect(resolve(49, " ", [], home) == .passThrough)
        #expect(resolve(0, "m", [], home) == .passThrough)
    }

    @Test func playerKeysNeedNoModifiers() {
        #expect(resolve(49, " ", .command, playing) == .passThrough)
        #expect(resolve(0, "m", .shift, playing) == .passThrough)
    }

    @Test func spaceTogglesWhenThereIsMedia() {
        #expect(resolve(49, " ", [], playing) == player(.togglePlayPause))
        var queued = emptyPlayer
        queued.hasQueue = true
        #expect(resolve(49, " ", [], queued) == player(.togglePlayPause))
    }

    @Test func spaceStartsTheListWhenNothingIsLoaded() {
        #expect(resolve(49, " ", [], emptyPlayer) == player(.playFirstVisible))
    }

    @Test func heldSpaceDoesNotToggleAgain() {
        #expect(resolve(49, " ", isRepeat: true, playing) == player(.none))
    }

    @Test func arrowsSkipOnlyWhenSomethingIsLoaded() {
        #expect(resolve(123, nil, [], playing) == player(.skip(seconds: -5)))
        #expect(resolve(124, nil, [], playing) == player(.skip(seconds: 5)))
        #expect(resolve(123, nil, [], emptyPlayer) == .passThrough)
        #expect(resolve(124, nil, [], emptyPlayer) == .passThrough)
    }

    @Test func heldArrowsKeepSkipping() {
        #expect(resolve(124, nil, [], isRepeat: true, playing) == player(.skip(seconds: 5)))
    }

    @Test func upAndDownAlwaysChangeTheVolume() {
        #expect(resolve(126, nil, [], emptyPlayer) == player(.volumeUp))
        #expect(resolve(125, nil, [], emptyPlayer) == player(.volumeDown))
    }

    @Test func muteIgnoresRepeats() {
        #expect(resolve(46, "m", [], playing) == player(.toggleMute))
        #expect(resolve(46, "M", [], playing) == player(.toggleMute))
        #expect(resolve(46, "m", isRepeat: true, playing) == player(.none))
    }

    @Test func markNeedsATrackAndIgnoresRepeats() {
        #expect(resolve(11, "b", [], playing) == player(.mark))
        #expect(resolve(11, "b", isRepeat: true, playing) == player(.none))
        #expect(resolve(11, "b", [], home) == .passThrough)
    }

    @Test func fullScreenOnlyForAVideo() {
        var video = playing
        video.showingVideo = true
        video.canShowVideo = true
        #expect(resolve(3, "f", [], video) == player(.toggleFullScreen))

        var hidden = playing
        hidden.canShowVideo = true
        #expect(resolve(3, "f", [], hidden) == player(.showVideo))

        #expect(resolve(3, "f", [], playing) == .passThrough)
        #expect(resolve(3, "f", isRepeat: true, video) == player(.none))
    }

    @Test func nextAndPreviousNeedMedia() {
        #expect(resolve(45, "n", [], playing) == player(.next))
        #expect(resolve(35, "p", [], playing) == player(.previous))
        #expect(resolve(45, "n", [], emptyPlayer) == .passThrough)
        #expect(resolve(35, "p", [], emptyPlayer) == .passThrough)
    }

    @Test func otherKeysPassThrough() {
        #expect(resolve(0, "a", [], playing) == .passThrough)
        #expect(resolve(36, nil, [], playing) == .passThrough)
    }

    @Test func tabKeysStillWorkOnThePlayerTab() {
        #expect(resolve(18, "1", .command, playing) == .perform(.selectTab(0)))
    }
}

struct OutsideClickTests {
    private func close(_ screens: [NotchScreenState], blocked: Bool = false, editing: Bool = false) -> Bool {
        NotchKeyboard.shouldCloseOnOutsideClick(openScreens: screens, closeIsBlocked: blocked, isEditingText: editing)
    }

    @Test func closesAPinnedNotch() {
        #expect(close([NotchScreenState(isPinnedOpen: true)]))
    }

    @Test func leavesANotchThatOpenedByItself() {
        #expect(!close([NotchScreenState(isPinnedOpen: false)]))
    }

    @Test func nothingOpenMeansNothingToClose() {
        #expect(!close([]))
    }

    @Test func staysOpenWhileThePointerIsOverAnyScreen() {
        let pinned = NotchScreenState(isPinnedOpen: true)
        let hovered = NotchScreenState(isPinnedOpen: false, isPointerOver: true)
        #expect(!close([pinned, hovered]))
    }

    @Test func staysOpenForADragOrAPopover() {
        #expect(!close([NotchScreenState(isPinnedOpen: true, isDropTargeted: true)]))
        #expect(!close([NotchScreenState(isPinnedOpen: true, isPopoverActive: true)]))
    }

    @Test func staysOpenWhileSharingOrTyping() {
        let pinned = [NotchScreenState(isPinnedOpen: true)]
        #expect(!close(pinned, blocked: true))
        #expect(!close(pinned, editing: true))
    }
}

struct ShelfDragAndHomeTests {
    private func closes(pinned: Bool = false, over: Bool = false, targeted: Bool = false, popover: Bool = false, blocked: Bool = false) -> Bool {
        NotchKeyboard.shouldCloseAfterShelfDrag(isPinnedOpen: pinned, isPointerOver: over, isDropTargeted: targeted,
                                                isPopoverActive: popover, closeIsBlocked: blocked)
    }

    @Test func closesAfterADragOut() { #expect(closes()) }
    @Test func keepsAPinnedNotch() { #expect(!closes(pinned: true)) }
    @Test func keepsANotchTheDragCameBackTo() { #expect(!closes(over: true)); #expect(!closes(targeted: true)) }
    @Test func keepsANotchWithAPopoverOrSharing() { #expect(!closes(popover: true)); #expect(!closes(blocked: true)) }

    @Test func homeOnlyWhenRememberingAndEveryNotchIsClosed() {
        #expect(NotchKeyboard.shouldResetToHome(rememberEnabled: true, anyNotchOpen: false))
        #expect(!NotchKeyboard.shouldResetToHome(rememberEnabled: true, anyNotchOpen: true))
        #expect(!NotchKeyboard.shouldResetToHome(rememberEnabled: false, anyNotchOpen: false))
    }

    @Test func anEmptyShelfIsNotRemembered() {
        #expect(!NotchKeyboard.remembersPageOnClose(rememberEnabled: true, isShelfPage: true, shelfIsEmpty: true))
        #expect(NotchKeyboard.remembersPageOnClose(rememberEnabled: true, isShelfPage: true, shelfIsEmpty: false))
        #expect(NotchKeyboard.remembersPageOnClose(rememberEnabled: true, isShelfPage: false, shelfIsEmpty: true))
        #expect(!NotchKeyboard.remembersPageOnClose(rememberEnabled: false, isShelfPage: false, shelfIsEmpty: false))
        #expect(!NotchKeyboard.remembersPageOnClose(rememberEnabled: true, isShelfPage: false, shelfIsEmpty: false,
                                                    pageChosenByApp: true))
    }

    @Test func expiredRememberedPageIsDroppedAtOpening() {
        #expect(NotchKeyboard.rememberedPageExpired(closedFor: 600, lifetime: 120, anyNotchOpen: false))
        #expect(!NotchKeyboard.rememberedPageExpired(closedFor: 30, lifetime: 120, anyNotchOpen: false))
        #expect(!NotchKeyboard.rememberedPageExpired(closedFor: 600, lifetime: 120, anyNotchOpen: true))
        #expect(!NotchKeyboard.rememberedPageExpired(closedFor: nil, lifetime: 120, anyNotchOpen: false))
    }
}
