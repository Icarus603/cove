import XCTest
import CodeIslandCore
@testable import AgentHub

/// Which session is on screen, for the hosts that can say (a Claude Desktop Code session) and the hosts that cannot (an IDE's terminal,
/// a native agent app).
final class HostVisibilityTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cove-claude-focus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("acct/org"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Writes `local_<name>.json` the way Claude Desktop does, with a stamp when given, and a modification time that moves on each call.
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    @discardableResult
    private func write(_ name: String, focusedAt: Int64?, body: String? = nil) throws -> URL {
        let url = directory.appendingPathComponent("acct/org/local_\(name).json")
        let json = body ?? (focusedAt.map { "{\"sessionId\":\"local_\(name)\",\"lastFocusedAt\":\($0),\"title\":\"x\"}" } ?? "{\"sessionId\":\"local_\(name)\"}")
        try json.write(to: url, atomically: true, encoding: .utf8)
        clock = clock.addingTimeInterval(10)
        try FileManager.default.setAttributes([.modificationDate: clock], ofItemAtPath: url.path)
        return url
    }

    private func index() -> ClaudeDesktopFocusIndex { ClaudeDesktopFocusIndex(root: directory, minInterval: 0) }

    // MARK: The adapter

    func testTheSessionWithTheNewestStampIsTheOneOnScreen() throws {
        try write("a", focusedAt: 1_000)
        try write("b", focusedAt: 2_000)
        let focus = index()
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_b"), true)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a"), false)
    }

    func testSwitchingSessionsMovesTheAnswer() throws {
        try write("a", focusedAt: 1_000)
        try write("b", focusedAt: 2_000)
        let focus = index()
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a"), false)
        // Claude Desktop stamps the session that is switched to.
        try write("a", focusedAt: 3_000)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a"), true)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_b"), false)
    }

    func testASessionWithoutAStampOrAFileCannotBeTold() throws {
        try write("a", focusedAt: 1_000)
        try write("nostamp", focusedAt: nil)
        let focus = index()
        XCTAssertNil(focus.isDisplayed(hostSessionId: "local_nostamp"))
        XCTAssertNil(focus.isDisplayed(hostSessionId: "local_missing"))
        // Nothing stamped anywhere: nothing to compare.
        XCTAssertNil(ClaudeDesktopFocusIndex(root: directory.appendingPathComponent("nowhere"), minInterval: 0).isDisplayed(hostSessionId: "local_a"))
    }

    func testAFileCaughtHalfWrittenKeepsTheLastKnownStamp() throws {
        try write("a", focusedAt: 1_000)
        try write("b", focusedAt: 2_000)
        let focus = index()
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_b"), true)
        // Half a file does not parse: the answer stays as it was, and the next look sees the finished file.
        try write("b", focusedAt: nil, body: "{\"sessionId\":\"local_b\",\"lastFoc")
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_b"), true)
        try write("a", focusedAt: 5_000)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a"), true)
    }

    func testARemovedSessionNoLongerCounts() throws {
        let newest = try write("b", focusedAt: 2_000)
        try write("a", focusedAt: 1_000)
        let focus = index()
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a"), false)
        try FileManager.default.removeItem(at: newest)
        XCTAssertEqual(focus.isDisplayed(hostSessionId: "local_a"), true)
    }

    func testTheDecisionAlone() {
        XCTAssertEqual(ClaudeDesktopFocusIndex.isDisplayed("x", in: ["x": 5, "y": 5]), true, "a tie is still on screen")
        XCTAssertEqual(ClaudeDesktopFocusIndex.isDisplayed("x", in: ["x": 4, "y": 5]), false)
        XCTAssertNil(ClaudeDesktopFocusIndex.isDisplayed("x", in: [:]))
    }

    // MARK: Hosts Cove cannot look inside

    private func withSettings(coarse: Bool, _ body: () -> Void) {
        let key = SettingsKey.smartSuppressCoarse
        let saved = UserDefaults.standard.object(forKey: key)
        let savedProbe = TerminalVisibilityDetector.probe
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            TerminalVisibilityDetector.probe = savedProbe
        }
        UserDefaults.standard.set(coarse, forKey: key)
        TerminalVisibilityDetector.probe = TerminalVisibilityDetector.Probe(isTerminalFrontmost: { _ in true }, isSessionTabVisible: { _ in true })
        body()
    }

    private var ideTerminal: SessionSnapshot {
        var session = SessionSnapshot()
        session.termBundleId = "com.microsoft.VSCode"
        session.source = "claude"
        return session
    }

    private var nativeApp: SessionSnapshot {
        var session = SessionSnapshot()
        session.termBundleId = "com.todesktop.230313mzl4w4u92"
        session.source = "cursor"
        return session
    }

    private var coworkTask: SessionSnapshot {
        var session = SessionSnapshot()
        session.termBundleId = AppState.claudeDesktopBundleId
        session.source = "claude"
        return session
    }

    private var claudeDesktopCode: SessionSnapshot {
        var session = SessionSnapshot()
        session.termBundleId = AppState.claudeDesktopBundleId
        session.claudeDesktopSessionId = "local_123"
        session.source = "claude"
        return session
    }

    private var terminalTab: SessionSnapshot {
        var session = SessionSnapshot()
        session.termBundleId = "com.googlecode.iterm2"
        session.source = "claude"
        return session
    }

    func testWhichHostsAreCoarse() {
        XCTAssertTrue(TerminalVisibilityDetector.isCoarseHost(ideTerminal))
        XCTAssertTrue(TerminalVisibilityDetector.isCoarseHost(nativeApp))
        XCTAssertTrue(TerminalVisibilityDetector.isCoarseHost(coworkTask))
        // A terminal tab and a Claude Desktop Code session answer for the session itself.
        XCTAssertFalse(TerminalVisibilityDetector.isCoarseHost(terminalTab))
        XCTAssertFalse(TerminalVisibilityDetector.isCoarseHost(claudeDesktopCode))
    }

    func testAppInFrontCountsAsInViewForACoarseHostByDefault() {
        withSettings(coarse: true) {
            for session in [ideTerminal, nativeApp, coworkTask] {
                XCTAssertTrue(TerminalVisibilityDetector.isTerminalFrontmostForSession(session))
                XCTAssertTrue(TerminalVisibilityDetector.isSessionTabVisible(session))
            }
        }
    }

    func testWithTheSettingOffACoarseHostIsNeverSuppressed() {
        withSettings(coarse: false) {
            for session in [ideTerminal, nativeApp, coworkTask] {
                XCTAssertFalse(TerminalVisibilityDetector.isTerminalFrontmostForSession(session))
                XCTAssertFalse(TerminalVisibilityDetector.isSessionTabVisible(session))
            }
        }
    }

    func testTheSettingDoesNotTouchHostsThatCanAnswer() {
        withSettings(coarse: false) {
            // Their answer comes from the probe, whatever the coarse setting says.
            XCTAssertTrue(TerminalVisibilityDetector.isTerminalFrontmostForSession(terminalTab))
            XCTAssertTrue(TerminalVisibilityDetector.isSessionTabVisible(terminalTab))
            XCTAssertTrue(TerminalVisibilityDetector.isTerminalFrontmostForSession(claudeDesktopCode))
        }
    }

    // MARK: Codex desktop

    private var codexThread: SessionSnapshot {
        var session = SessionSnapshot()
        session.source = "codex"
        session.termBundleId = AppState.codexAppBundleId
        session.sessionTitle = "Reply to a greeting"
        return session
    }

    func testTheThreadOnScreenIsTheOneWhoseNameIsTheWindowTitle() {
        let name = "Reply to a greeting"
        XCTAssertEqual(TerminalVisibilityDetector.codexThreadDisplayed(windowTitle: name, sessionTitle: name), true)
        XCTAssertEqual(TerminalVisibilityDetector.codexThreadDisplayed(windowTitle: "  reply TO a greeting ", sessionTitle: name), true)
        XCTAssertEqual(TerminalVisibilityDetector.codexThreadDisplayed(windowTitle: "Another thread", sessionTitle: name), false)
    }

    func testCodexCannotBeToldWhenTheWindowShowsNoThreadOrTheNameIsMissing() {
        // A new chat and the moment one is made carry the app's own name, or nothing.
        for generic in ["ChatGPT", "Codex", "", "   "] {
            XCTAssertNil(TerminalVisibilityDetector.codexThreadDisplayed(windowTitle: generic, sessionTitle: "Reply to a greeting"))
        }
        XCTAssertNil(TerminalVisibilityDetector.codexThreadDisplayed(windowTitle: nil, sessionTitle: "Reply to a greeting"))
        XCTAssertNil(TerminalVisibilityDetector.codexThreadDisplayed(windowTitle: "Reply to a greeting", sessionTitle: nil))
        XCTAssertNil(TerminalVisibilityDetector.codexThreadDisplayed(windowTitle: "Reply to a greeting", sessionTitle: "  "))
    }

    func testWhichSessionsAreCodexDesktopOnes() {
        XCTAssertTrue(TerminalVisibilityDetector.isCodexDesktopSession(codexThread))
        // A Codex CLI session in a terminal is not, and neither is a hook session whose process the app did not start.
        var terminal = SessionSnapshot()
        terminal.source = "codex"
        terminal.termBundleId = "com.googlecode.iterm2"
        XCTAssertFalse(TerminalVisibilityDetector.isCodexDesktopSession(terminal))
        var hook = SessionSnapshot()
        hook.source = "codex"
        hook.cliPid = getpid()
        XCTAssertFalse(TerminalVisibilityDetector.isCodexDesktopSession(hook))
        var noPid = SessionSnapshot()
        noPid.source = "codex"
        XCTAssertFalse(TerminalVisibilityDetector.isCodexDesktopSession(noPid))
    }

    func testACodexDesktopThreadHasAnAdapterSoItIsNotACoarseHost() {
        XCTAssertFalse(TerminalVisibilityDetector.isCoarseHost(codexThread))
        withSettings(coarse: false) {
            // Its answer comes from the probe, whatever the coarse setting says.
            XCTAssertTrue(TerminalVisibilityDetector.isTerminalFrontmostForSession(codexThread))
            XCTAssertTrue(TerminalVisibilityDetector.isSessionTabVisible(codexThread))
        }
    }

    func testAHookSessionOfTheCodexAppIsNotLeftOutOfSmartSuppress() {
        // With no host of its own a session was never suppressed; the app's own hook sessions must not fall in that gap.
        var session = codexThread
        session.termBundleId = nil
        XCTAssertFalse(TerminalVisibilityDetector.isCodexDesktopSession(session), "no app is running to be an ancestor in a test")
    }

    func testJumpValidationIgnoresTheSetting() {
        // A click that raised the host app landed, whatever Smart Suppress thinks of that host.
        withSettings(coarse: false) {
            XCTAssertTrue(TerminalVisibilityDetector.didJumpLand(ideTerminal))
        }
    }
}
