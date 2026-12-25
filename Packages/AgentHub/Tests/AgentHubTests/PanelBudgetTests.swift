import XCTest
@testable import AgentHub

/// The height the host gives the panel: the notch tab has 410pt, less than the standalone panel's window, and the rows must scroll
/// sooner there instead of the panel running off the bottom of its window.
final class PanelBudgetTests: XCTestCase {
    func testWithoutABudgetTheListKeepsItsOwnRoom() {
        XCTAssertEqual(SessionListMetrics.scrollHeight(maxVisibleSessions: 5), 450)
        XCTAssertEqual(SessionListMetrics.scrollHeight(maxVisibleSessions: 3), 270)
    }

    func testABudgetCapsTheScrollingRowsAndLeavesRoomForTheFooter() {
        let footer = SessionListMetrics.footerAllowance
        XCTAssertEqual(SessionListMetrics.scrollHeight(maxVisibleSessions: 5, budget: 410), 410 - footer)
        // Few sessions need less than the budget allows: nothing is taken from them.
        XCTAssertEqual(SessionListMetrics.scrollHeight(maxVisibleSessions: 3, budget: 410), 270)
        // A very small budget still shows a whole row.
        XCTAssertEqual(SessionListMetrics.scrollHeight(maxVisibleSessions: 5, budget: 100), SessionListMetrics.heightPerSession)
    }

    func testAListThatFitsTheWindowButNotTheBudgetScrolls() {
        // 400pt of rows fit the standalone panel's 450pt, but not the notch's 410pt with its footer.
        XCTAssertFalse(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 4, contentHeight: 400, maxVisibleSessions: 5))
        XCTAssertTrue(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 4, contentHeight: 400, maxVisibleSessions: 5, budget: 410))
    }

    func testTheCompletionCardNeverScrollsTheListItScrollsItsReply() {
        XCTAssertFalse(SessionListMetrics.needsScroll(isCompletionCard: true, sessionCount: 1, contentHeight: 900, maxVisibleSessions: 5, budget: 410))
    }

    func testTheReplyTakesWhatTheBudgetLeavesAfterTheCardAroundIt() {
        let chrome = CompletionCardChrome(height: 150, replies: 1)
        let room = CompletionReplyMetrics.maxHeight(windowHeight: 410, chrome: chrome, maxVisibleSessions: 5, maxPanelHeight: 560, minimumHeight: 40)
        XCTAssertEqual(room, 410 - 150 - CompletionReplyMetrics.bottomMargin)
        // Without a budget it sized itself for the standalone window: 510pt, a hundred more than the notch has.
        let unbudgeted = CompletionReplyMetrics.maxHeight(windowHeight: 0, chrome: chrome, maxVisibleSessions: 5, maxPanelHeight: 560, minimumHeight: 40)
        XCTAssertEqual(unbudgeted - room, 100)
    }
}
