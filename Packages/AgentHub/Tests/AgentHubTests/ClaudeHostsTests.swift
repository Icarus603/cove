import XCTest
import CodeIslandCore
@testable import AgentHub

/// Several Claude Desktops on one Mac, and command-line agents in any terminal.
final class ClaudeHostsTests: XCTestCase {
    private let original = AppState.claudeDesktopBundleId
    private let second = "test.claude-copy"
    private var directory: URL!
    private var savedSchemes: ((String) -> Set<String>?)!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cove-claude-hosts-\(UUID().uuidString)", isDirectory: true)
        savedSchemes = ClaudeDesktopApp.urlSchemes
        ClaudeDesktopApp.urlSchemes = { ["test.claude-copy": ["claude"], "test.editor": ["editor"]][$0] }
    }

    override func tearDownWithError() throws {
        ClaudeDesktopApp.urlSchemes = savedSchemes
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ root: String, _ name: String, _ stamp: Int64) throws {
        let folder = directory.appendingPathComponent("\(root)/acct/org")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("local_\(name).json")
        try "{\"lastFocusedAt\":\(stamp)}".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(stamp))], ofItemAtPath: url.path)
    }

    private func index(_ log: FrontAppLog = FrontAppLog()) -> ClaudeDesktopFocusIndex {
        let roots = ["one", "two"].map { directory.appendingPathComponent($0) }
        return ClaudeDesktopFocusIndex(roots: { roots }, minInterval: 0, frontApp: { log.app(at: $0) })
    }

    private func session(_ bundle: String?, desktopId: String? = "local_a", source: String = "claude") -> SessionSnapshot {
        var session = SessionSnapshot()
        session.source = source
        session.termBundleId = bundle
        session.claudeDesktopSessionId = desktopId
        return session
    }

    func testAnyAppThatOpensClaudeLinksIsAClaudeDesktop() {
        XCTAssertTrue(ClaudeDesktopApp.isInstance(original))
        XCTAssertTrue(ClaudeDesktopApp.isInstance(second))
        XCTAssertFalse(ClaudeDesktopApp.isInstance("test.editor"))
        XCTAssertFalse(ClaudeDesktopApp.isInstance("test.unknown"))
        XCTAssertFalse(ClaudeDesktopApp.isInstance(nil))
    }

    func testASessionOfASecondClaudeDesktopAnswersForItself() {
        XCTAssertFalse(TerminalVisibilityDetector.isCoarseHost(session(second)))
        XCTAssertTrue(TerminalVisibilityDetector.isCoarseHost(session(second, desktopId: nil)))
        XCTAssertFalse(ClaudeDesktopApp.isCodeSession(session("com.googlecode.iterm2")), "a terminal that inherited the id")
        XCTAssertEqual(session(second).terminalBadgeLabel, "Claude")
    }

    func testOnlyItsOwnClaudeDesktopInFrontCounts() {
        XCTAssertTrue(TerminalVisibilityDetector.isInFront(second, claudeDesktopOf: session(second)))
        XCTAssertFalse(TerminalVisibilityDetector.isInFront(original, claudeDesktopOf: session(second)))
        XCTAssertFalse(TerminalVisibilityDetector.isInFront(second, claudeDesktopOf: session(original)))
        XCTAssertTrue(TerminalVisibilityDetector.isInFront(second, claudeDesktopOf: session(nil)))
    }

    func testAJumpOpensTheClaudeDesktopTheSessionRunsIn() {
        XCTAssertEqual(ClaudeDesktopApp.bundleId(for: session(second)), second)
        XCTAssertEqual(ClaudeDesktopApp.bundleId(for: session(original)), original)
        XCTAssertEqual(ClaudeDesktopApp.bundleId(for: session(nil)), original)
    }

    func testAnOldCopyInAnotherAccountDoesNotHideTheNewStamp() throws {
        try write("one", "a", 3_000)
        try write("two", "a", 1_000)
        try write("two", "b", 2_000)
        XCTAssertEqual(index().isDisplayed(hostSessionId: "local_a", in: original), true)
        XCTAssertEqual(index().isDisplayed(hostSessionId: "local_b", in: original), false)
    }

    func testEachClaudeDesktopKeepsItsOwnSessionOnScreen() throws {
        let log = FrontAppLog()
        log.record(original, at: 10_000)
        log.record(second, at: 20_000)
        log.record(original, at: 30_000)   // back, and not stamped yet
        try write("one", "a", 12_000)
        try write("two", "b", 22_000)
        try write("one", "b", 22_000)      // copied over by a sync tool
        let focus = index(log)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a", in: original), true)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_b", in: original), false)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_b", in: second), true)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a", in: second), false)
    }

    func testStampsFromBeforeCoveWasOpenGoByWhereEachSessionRuns() throws {
        try write("one", "a", 1_000)
        try write("two", "b", 2_000)
        let focus = index()
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a", in: original), false, "nothing says b is another app's")
        focus.setHosts(["local_a": original, "local_b": second])
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a", in: original), true)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_b", in: second), true)
    }

    func testAStampReplacedByAnotherClaudeDesktopIsRemembered() throws {
        let log = FrontAppLog()
        log.record(original, at: 10_000)
        log.record(second, at: 20_000)
        try write("one", "b", 11_000)
        try write("one", "a", 12_000)
        let focus = index(log)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a", in: original), true)
        try write("one", "a", 22_000)      // the same session, opened in the other one
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a", in: original), true)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a", in: second), true)
    }

    func testTheAppInFrontIsNotGuessedRightBeforeASwitch() {
        let log = FrontAppLog()
        XCTAssertNil(log.app(at: 5_000))
        log.record("One", at: 1_000)
        log.record("Two", at: 5_000)
        XCTAssertNil(log.app(at: 4_800))
        XCTAssertEqual(log.app(at: 5_000), "two")
        XCTAssertEqual(log.app(at: 3_000), "one")
        XCTAssertNil(log.app(at: 100))
    }

    func testACommandLineAgentWithoutAHostGetsTheAppItRunsIn() {
        for source in ["claude", "codex", "gemini"] {
            var cli = session(nil, desktopId: nil, source: source)
            cli.cliPid = 42
            XCTAssertEqual(HostProcess.resolvingHost(cli, owningApp: { $0 == 42 ? "test.terminal" : nil }).termBundleId, "test.terminal", source)
            XCTAssertNil(HostProcess.resolvingHost(cli, owningApp: { _ in nil }).termBundleId, "a detached process has none")
            cli.termBundleId = "com.mitchellh.ghostty"
            XCTAssertEqual(HostProcess.resolvingHost(cli, owningApp: { _ in "test.terminal" }).termBundleId, "com.mitchellh.ghostty")
        }
    }
}
