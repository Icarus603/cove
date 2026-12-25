import AppKit
import ApplicationServices
import CodeIslandCore

/// Detects whether a session's terminal tab/pane is currently the active (visible) one.
/// Used by smart-suppress to avoid notifying when the user is already looking at the session.
///
/// Two detection levels:
/// - **App-level** (`isTerminalFrontmostForSession`): fast, main-thread safe, checks if the
///   terminal app is the frontmost application. No AppleScript or subprocess calls.
/// - **Tab-level** (`isSessionTabVisible`): precise, checks the specific tab/session/pane.
///   Uses AppleScript or CLI calls that may block 50-200ms. Call from background thread only.
///
/// Supported tab-level detection:
/// - iTerm2: session ID match
/// - Ghostty: CWD match via System Events window title
/// - Terminal.app: TTY match on selected tab
/// - WezTerm: CLI pane query by TTY/CWD
/// - Kaku: same shape as WezTerm (it's a fork)
/// - Zellij: active pane id via `zellij action list-panes --json`
/// - kitty: CLI window query by ID/CWD
/// - tmux: active pane match
/// - Claude Desktop, any instance: its focus stamps (`ClaudeDesktopFocusIndex`)
/// - Others: falls back to app-level only
struct TerminalVisibilityDetector {

    // MARK: - Probe (what callers consult)

    /// The two checks as one swappable pair. Every caller — Smart Suppress,
    /// follow-up reminders, jump validation, the question card — goes through
    /// `probe`, so a test process never reads the real frontmost app or scripts
    /// the terminal of whoever runs the suite: it gets `.unknown` unless a test
    /// installs its own answer.
    struct Probe: Sendable {
        /// App level; cheap enough for the main thread.
        let isTerminalFrontmost: @Sendable (SessionSnapshot) -> Bool
        /// Tab level; may block on AppleScript or a terminal CLI.
        let isSessionTabVisible: @Sendable (SessionSnapshot) -> Bool
        /// Can a jump land on the session at all? False for a Codex session
        /// whose tmux pane can't be told apart from another session's
        /// (`CodexTmuxRouting.Resolution.ambiguous`): its jump only raises the
        /// terminal, so the terminal being in front proves nothing. May block.
        var isSessionLocatable: @Sendable (SessionSnapshot) -> Bool = { _ in true }

        /// The real desktop: frontmost app, window list, AppleScript, CLIs.
        static let live = Probe(
            isTerminalFrontmost: { TerminalVisibilityDetector.liveIsTerminalFrontmost($0) },
            isSessionTabVisible: { TerminalVisibilityDetector.liveIsSessionTabVisible($0) },
            isSessionLocatable: { TerminalVisibilityDetector.liveIsSessionLocatable($0) }
        )

        /// "Can't tell" — what the detector already answers for a terminal it
        /// cannot inspect: not visible, so nothing is suppressed.
        static let unknown = Probe(
            isTerminalFrontmost: { _ in false },
            isSessionTabVisible: { _ in false }
        )
    }

    /// Read from any thread; tests swap it.
    static var probe: Probe {
        get {
            probeLock.lock()
            defer { probeLock.unlock() }
            return installedProbe
        }
        set {
            probeLock.lock()
            installedProbe = newValue
            probeLock.unlock()
        }
    }

    private static let probeLock = NSLock()
    private static var installedProbe: Probe = RuntimeEnvironment.isRunningTests ? .unknown : .live

    /// Fast check: is the session's terminal app the frontmost application?
    /// Safe to call from the main thread — no AppleScript or subprocess calls.
    ///
    /// None of the checks look at a remote session: its terminal, tmux pane,
    /// iTerm session, Kitty window or pid are its own host's, so asking this
    /// Mac's terminals (and running their CLIs) about them answers nothing
    /// about it. Can't tell — not visible, so nothing is suppressed.
    static func isTerminalFrontmostForSession(_ session: SessionSnapshot) -> Bool {
        guard !session.isRemote else { return false }
        let session = HostProcess.resolvingHost(session)
        if isCoarseHost(session), !coarseHostsSuppress { return false }
        return probe.isTerminalFrontmost(session)
    }

    /// Full check: is the session's specific tab/pane currently visible?
    /// **Call from a background thread only** — AppleScript/CLI calls may block 50-200ms.
    static func isSessionTabVisible(_ session: SessionSnapshot) -> Bool {
        guard !session.isRemote else { return false }
        let session = HostProcess.resolvingHost(session)
        if isCoarseHost(session), !coarseHostsSuppress { return false }
        return probe.isSessionTabVisible(session)
    }

    // MARK: - Hosts Cove cannot look inside

    /// A host whose app can show several sessions and whose own state Cove cannot read: an IDE's integrated terminal, a native agent
    /// app (Cursor, Trae...), a harness's desktop app, a Claude Desktop Cowork task. All it can say is whether the app is in front,
    /// not which session is showing. Hosts with an adapter (a terminal tab, a Claude Desktop Code session) are not here: they answer
    /// for the session itself.
    static func isCoarseHost(_ session: SessionSnapshot) -> Bool {
        // A Codex desktop session has an adapter too (the window title).
        if isCodexDesktopSession(session) { return false }
        // A Claude Desktop Code session has an adapter (`ClaudeDesktopFocusIndex`), though its app also counts as an "IDE" below.
        if ClaudeDesktopApp.isCodeSession(session) { return false }
        if let harness = session.hostHarness {
            if case .desktopApp = harness.surface { return true }
            return false
        }
        if session.isNativeAppMode || session.isIDETerminal { return true }
        return session.claudeDesktopSessionId == nil && ClaudeDesktopApp.isInstance(session.termBundleId)
    }

    /// "Smart Suppress" for a coarse host: with this on (the default, and what Cove has always done), the app being in front counts as
    /// the session being in view. Off, such a session is suppressed only when Cove can tell it is on screen, which for these hosts is
    /// never, so its cards always show.
    static var coarseHostsSuppress: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.smartSuppressCoarse)
    }

    /// Jump validation: did a click on this session land on it? Its tab is
    /// showing, or its terminal is in front — unless the session can't be
    /// located, where the jump only raised the terminal.
    /// **Call from a background thread only**, like `isSessionTabVisible`.
    static func didJumpLand(_ session: SessionSnapshot) -> Bool {
        guard !session.isRemote else { return false }
        let session = HostProcess.resolvingHost(session)
        let probe = self.probe
        if probe.isSessionTabVisible(session) { return true }
        return probe.isTerminalFrontmost(session) && probe.isSessionLocatable(session)
    }

    // MARK: - App-level check (main-thread safe, no blocking)

    private static func liveIsTerminalFrontmost(_ session: SessionSnapshot) -> Bool {
        // Harness-hosted (T3 Code): the harness is where the session lives,
        // not the terminal its inherited env names (#321).
        if let harness = session.hostHarness {
            return HostHarnessSupport.isFrontmost(harness)
        }
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return false }
        let frontBundleId = frontApp.bundleIdentifier?.lowercased() ?? ""

        if isGhosttySessionVisibleInAnyWindow(session) {
            return true
        }

        // A Claude Desktop Code session: in front only if it is the session the app is showing. Can't tell: the app being in front
        // is all there is, so it follows the coarse setting.
        if let hostId = session.claudeDesktopSessionId, ClaudeDesktopApp.isCodeSession(session) {
            guard isInFront(frontBundleId, claudeDesktopOf: session) else { return false }
            return ClaudeDesktopFocusIndex.shared.isDisplayed(hostSessionId: hostId, in: frontBundleId) ?? coarseHostsSuppress
        }

        // A Codex desktop session: its app in front is the coarse answer here; which thread the window shows is the tab-level check.
        if isCodexDesktopSession(session) {
            return frontBundleId == AppState.codexAppBundleId
        }

        if isWarpSession(session) {
            guard frontBundleId == "dev.warp.warp-stable" else { return false }
            return isWarpSessionTabActive(session)
        }

        if let termBundleId = session.termBundleId?.lowercased(),
           !termBundleId.isEmpty {
            // Bundle ID is known — match exclusively by bundle ID, don't fall through
            // to TERM_PROGRAM (avoids Warp's TERM_PROGRAM=Apple_Terminal false positive)
            return frontBundleId == termBundleId
        }

        guard let termApp = session.termApp else { return false }

        let frontName = frontApp.localizedName?.lowercased() ?? ""
        let term = termApp.lowercased()
            .replacingOccurrences(of: ".app", with: "")
            .replacingOccurrences(of: "apple_", with: "")
        let normalizedFront = frontName.replacingOccurrences(of: ".app", with: "")

        return normalizedFront.contains(term)
            || term.contains(normalizedFront)
            || frontBundleId.contains(term)
    }

    // MARK: - Tab-level check (background thread only)

    private static func liveIsSessionTabVisible(_ session: SessionSnapshot) -> Bool {
        // Fast path: terminal not even frontmost
        guard liveIsTerminalFrontmost(session) else { return false }

        // Harness desktop app in front: like a native agent app, the app IS
        // the session surface. A browser in front says nothing about which
        // tab is showing, so it never counts as the session being visible.
        if let harness = session.hostHarness {
            if case .desktopApp = harness.surface { return true }
            return false
        }

        // Claude Desktop (Cowork / Code tab): if we can read the front window's title,
        // suppress only when it matches this session or shows a generic/single window.
        if ClaudeDesktopApp.isInstance(session.termBundleId) || ClaudeDesktopApp.isCodeSession(session) {
            return isClaudeDesktopSessionVisible(session)
        }

        // The Codex desktop app shows one thread at a time and puts its title in the window title. Can't tell (a new chat, no
        // Accessibility): the app being in front is all there is, so it follows the coarse setting.
        if isCodexDesktopSession(session) {
            return isCodexThreadDisplayed(session) ?? coarseHostsSuppress
        }

        // Native app bundles (Cursor APP, Codex APP): app IS the session, suppress when frontmost
        if session.isNativeAppMode {
            return true
        }

        // IDE integrated terminals (VS Code, JetBrains): we can't query which internal
        // tool-window is focused without Accessibility permission, so fall back to the
        // app-frontmost signal — if the IDE is the frontmost app, assume the terminal is
        // effectively "in view" and let smart-suppress silence the notification (#112).
        // Trade-off: if the user has the editor focused and not the terminal pane, a
        // completion event is also suppressed. That's the same trade-off the OS makes
        // for any app-level "do not disturb while focused" heuristic.
        if session.isIDETerminal {
            return true
        }

        // Zellij multiplexer takes priority: it nests inside another terminal, so its pane
        // identity is what determines visibility regardless of the outer terminal app.
        if let zellijPane = session.zellijPaneId, !zellijPane.isEmpty {
            return isZellijPaneActive(paneId: zellijPane, sessionName: session.zellijSessionName)
        }

        // tmux takes priority: if session runs in a tmux pane, check that pane
        // regardless of which terminal app wraps tmux (iTerm2, Ghostty, etc.).
        // The pane is the one the jump targets, from the same resolution.
        if let pane = session.tmuxPane, !pane.isEmpty {
            switch CodexTmuxRouting.resolution(for: session, tmuxPath: findBinary("tmux")) {
            case .located(let located): return isTmuxPaneActive(located.id)
            case .ambiguous: return false
            case .unverified: return isTmuxPaneActive(pane)
            }
        }

        // Herdr owns the pane below the outer terminal. Route on the same
        // predicate `TerminalActivator` uses, so validation can never ask Herdr
        // about a jump that was actually handed to tmux/zellij.
        if HerdrController.shouldRoute(session), let identity = HerdrController.identity(from: session) {
            return HerdrController.isFocused(identity)
        }

        // Route by bundle ID first (precise), then by TERM_PROGRAM (fallback).
        // This avoids misrouting Warp (TERM_PROGRAM=Apple_Terminal) to Terminal.app.
        let bid = session.termBundleId?.lowercased() ?? ""
        if bid.contains("iterm2") || bid.contains("iterm") {
            return isITermSessionActive(session)
        }
        if bid.contains("ghostty") {
            return isGhosttyTabActive(session)
        }
        if bid == "com.apple.terminal" {
            return isTerminalAppTabActive(session)
        }
        if bid == "fun.tw93.kaku" {
            return isKakuTabActive(session)
        }
        if bid.contains("wezterm") {
            return isWezTermTabActive(session)
        }
        if bid.contains("kitty") {
            return isKittyWindowActive(session)
        }
        if bid == "dev.warp.warp-stable" {
            return isWarpSessionTabActive(session)
        }

        // Fallback: route by TERM_PROGRAM if bundle ID didn't match
        if let termApp = session.termApp {
            let lower = termApp.lowercased()
                .replacingOccurrences(of: ".app", with: "")
                .replacingOccurrences(of: "apple_", with: "")
            if lower.contains("iterm") { return isITermSessionActive(session) }
            if lower == "ghostty" { return isGhosttyTabActive(session) }
            if lower == "kaku" { return isKakuTabActive(session) }
            if lower.contains("wezterm") || lower.contains("wez") { return isWezTermTabActive(session) }
            if lower.contains("kitty") { return isKittyWindowActive(session) }
            // Don't match "terminal" here — Warp sets TERM_PROGRAM=Apple_Terminal
        }

        // A terminal Cove cannot look inside: it is in front, which is all there is, so it follows the coarse setting.
        return coarseHostsSuppress
    }

    private static func liveIsSessionLocatable(_ session: SessionSnapshot) -> Bool {
        CodexTmuxRouting.resolution(for: session, tmuxPath: findBinary("tmux")) != .ambiguous
    }

    private static func isWarpSession(_ session: SessionSnapshot) -> Bool {
        let bid = session.termBundleId?.lowercased() ?? ""
        let term = session.termApp?.lowercased() ?? ""
        return bid == "dev.warp.warp-stable" || term.contains("warp")
    }

    private static func isWarpSessionTabActive(_ session: SessionSnapshot) -> Bool {
        guard let cwd = session.cwd, !cwd.isEmpty else { return false }
        return (try? WarpPaneResolver().isActiveTab(cwd: cwd)) == true
    }

    /// Ghostty Quick Terminal can be visible while macOS still reports another app
    /// as frontmost. Treat a visible matching Ghostty window as "already in view"
    /// so smart-suppress does not pop approval/completion UI over the user's terminal.
    private static func isGhosttySessionVisibleInAnyWindow(_ session: SessionSnapshot) -> Bool {
        let lowerTerm = session.termApp?.lowercased() ?? ""
        let bid = session.termBundleId?.lowercased() ?? ""
        let isGhostty = bid.contains("ghostty") || lowerTerm == "ghostty" || lowerTerm == "xterm-ghostty"
        if isGhostty {
            guard let cwd = session.cwd, !cwd.isEmpty else { return false }
            let dirName = (cwd as NSString).lastPathComponent
            let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased() ?? ""
            if frontBundle == "com.mitchellh.ghostty" {
                return true
            }
            var cwdVariants = [cwd]
            let home = NSHomeDirectory()
            if cwd == home {
                cwdVariants.append("~")
            } else if cwd.hasPrefix(home + "/") {
                cwdVariants.append("~" + String(cwd.dropFirst(home.count)))
            }

            guard let windowList = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[String: Any]] else {
                return false
            }

            let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            for window in windowList {
                guard let owner = window[kCGWindowOwnerName as String] as? String,
                      let layer = window[kCGWindowLayer as String] as? Int,
                      layer == 0,
                      let bounds = window[kCGWindowBounds as String] as? [String: Any],
                      let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                      rect.width > 20,
                      rect.height > 20 else {
                    continue
                }
                let ownerPid = window[kCGWindowOwnerPID as String] as? pid_t
                if owner.lowercased().contains("ghostty") {
                    let title = (window[kCGWindowName as String] as? String ?? "").lowercased()
                    guard !title.isEmpty else { continue }
                    if title.contains(dirName.lowercased())
                        || cwdVariants.contains(where: { title.contains($0.lowercased()) })
                        || (session.sessionTitle.map { !$0.isEmpty && title.contains($0.lowercased()) } ?? false) {
                        return true
                    }
                } else if let frontPid, ownerPid == frontPid {
                    // Buried behind the frontmost application's window.
                    break
                }
            }
            return false
        }
        return false
    }

    // MARK: - Claude Desktop

    /// Whether the app in front is the Claude Desktop that runs `session` (any of them, when the session does not say which).
    static func isInFront(_ frontBundleId: String, claudeDesktopOf session: SessionSnapshot) -> Bool {
        guard let own = session.termBundleId?.lowercased(), !own.isEmpty else { return ClaudeDesktopApp.isInstance(frontBundleId) }
        return frontBundleId.lowercased() == own
    }

    private static func isClaudeDesktopSessionVisible(_ session: SessionSnapshot) -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication, let frontBundleId = frontApp.bundleIdentifier,
              isInFront(frontBundleId, claudeDesktopOf: session) else {
            return false
        }
        // The window title is "Claude" whichever session is open, so it cannot say which one it is. Claude Desktop's own focus
        // stamps can: the session with the newest one is on screen.
        if let hostId = session.claudeDesktopSessionId,
           let displayed = ClaudeDesktopFocusIndex.shared.isDisplayed(hostSessionId: hostId, in: frontBundleId) {
            return displayed
        }
        guard let focusedTitle = focusedWindowAttributes(for: frontApp.processIdentifier).title?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !focusedTitle.isEmpty,
              focusedTitle.caseInsensitiveCompare("Claude") != .orderedSame else {
            return true
        }
        guard let sessionTitle = session.sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sessionTitle.isEmpty else {
            return true
        }
        let lowerWin = focusedTitle.lowercased()
        let lowerSession = sessionTitle.lowercased()
        return lowerWin.contains(lowerSession) || lowerSession.contains(lowerWin)
    }

    // MARK: - Codex desktop

    /// Whether `session` is a thread of the Codex desktop app: the app-server's threads say so (`termBundleId`), and a hook from a Codex
    /// process that carries no host of its own is the app's when the app is among that process's ancestors.
    static func isCodexDesktopSession(_ session: SessionSnapshot) -> Bool {
        if session.termBundleId?.lowercased() == AppState.codexAppBundleId { return true }
        guard session.source == "codex", session.termBundleId == nil, session.termApp == nil, let pid = session.cliPid else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: AppState.codexAppBundleId)
            .contains { isPid(pid, sameOrDescendantOf: $0.processIdentifier) }
    }

    /// Titles the app shows when no thread is open yet, or while one is being made.
    private static let codexGenericTitles: Set<String> = ["", "chatgpt", "codex"]

    /// The decision from the two titles alone: the thread on screen is the one whose name is the window's title. `nil` when either is
    /// missing or the window shows no thread (it does not guess).
    static func codexThreadDisplayed(windowTitle: String?, sessionTitle: String?) -> Bool? {
        guard let window = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              let name = sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, !codexGenericTitles.contains(window.lowercased()) else { return nil }
        return window.caseInsensitiveCompare(name) == .orderedSame
    }

    /// `true`: the app's window shows this thread. `false`: the app is not in front, or shows another thread. `nil`: can't tell.
    private static func isCodexThreadDisplayed(_ session: SessionSnapshot) -> Bool? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier?.lowercased() == AppState.codexAppBundleId else { return false }
        let title = focusedWindowAttributes(for: frontApp.processIdentifier).title
        let known = codexThreadDisplayed(windowTitle: title, sessionTitle: session.sessionTitle)
        if known == true { return true }
        // The thread may have been named or renamed since its card last read the name.
        guard let id = session.providerSessionId, let current = SessionTitleStore.codexThreadName(sessionId: id) else { return known }
        return codexThreadDisplayed(windowTitle: title, sessionTitle: current)
    }

    private static func focusedWindowAttributes(for pid: pid_t) -> (title: String?, documentPath: String?) {
        let appElem = AXUIElementCreateApplication(pid)
        // An app that does not answer must not hold the check up for long.
        AXUIElementSetMessagingTimeout(appElem, 0.3)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
              let focusedRef else {
            return (nil, nil)
        }
        let win = focusedRef as! AXUIElement
        var titleRef: CFTypeRef?
        let title = AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef) == .success
            ? (titleRef as? String)
            : nil
        var docRef: CFTypeRef?
        let docPath: String? = {
            guard AXUIElementCopyAttributeValue(win, kAXDocumentAttribute as CFString, &docRef) == .success,
                  let raw = docRef as? String else { return nil }
            if let url = URL(string: raw), url.isFileURL { return url.path }
            return raw
        }()
        return (title, docPath)
    }

    // MARK: - iTerm2

    /// Check if the session's iTerm2 session ID matches the currently selected session.
    private static func isITermSessionActive(_ session: SessionSnapshot) -> Bool {
        // If we have a session ID, check precisely
        if let sessionId = session.itermSessionId, !sessionId.isEmpty {
            let escaped = escapeAppleScript(sessionId)
            let script = """
            tell application "iTerm2"
                try
                    set s to current session of current tab of current window
                    if unique ID of s is "\(escaped)" then return "true"
                end try
                return "false"
            end tell
            """
            return runAppleScriptSync(script)?.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
        }
        // No session ID — can't precisely identify tab, prefer showing notification
        return false
    }

    // MARK: - Ghostty

    private static func normalizePath(_ path: String) -> String {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return URL(fileURLWithPath: p).resolvingSymlinksInPath().path
    }

    private static func isPid(_ childPid: pid_t, sameOrDescendantOf ancestorPid: pid_t) -> Bool {
        guard childPid > 0, ancestorPid > 0 else { return false }
        var current = childPid
        var visited = Set<pid_t>()
        for _ in 0..<8 {
            if current == ancestorPid { return true }
            guard current > 1, !visited.contains(current) else { break }
            visited.insert(current)
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, size) == size else { break }
            let ppid = pid_t(info.pbi_ppid)
            guard ppid > 0, ppid != current else { break }
            current = ppid
        }
        return false
    }

    /// Check if Ghostty's focused terminal matches this session by TTY, foreground PID,
    /// working directory (via Ghostty's native scripting dictionary or AXDocument), or title.
    static func isGhosttyTabActive(_ session: SessionSnapshot) -> Bool {
        let inTmux = session.tmuxPane.map { !$0.isEmpty } ?? false
        let storedTty = session.ttyPath.flatMap { ($0.isEmpty || $0 == "/dev/tty") ? nil : $0 }
        let effectiveTty: String? = inTmux
            ? session.tmuxClientTty
            : (storedTty ?? session.cliPid.flatMap(ProcessRunner.ttyForPid))
        let normalizedCwd = session.cwd.flatMap { $0.isEmpty ? nil : normalizePath($0) }
        let dirName = normalizedCwd.map { ($0 as NSString).lastPathComponent.lowercased() }
        let sessionTitle = session.sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let script = """
        tell application "Ghostty"
            try
                if (count of windows) = 0 then return ""
                set ft to focused terminal of selected tab of front window
                set tTty to ""
                set tPid to ""
                set tWdr to ""
                set tName to ""
                try
                    set tTty to tty of ft
                end try
                try
                    set tPid to (pid of ft as text)
                end try
                try
                    set tWdr to working directory of ft
                end try
                try
                    set tName to name of ft
                end try
                return tTty & linefeed & tPid & linefeed & tWdr & linefeed & tName
            end try
        end tell
        return ""
        """
        // Not trimmed: a terminal that reports no TTY starts with an empty line, and dropping it would shift every field.
        if let raw = runAppleScriptSync(script),
           !raw.trimmingCharacters(in: .newlines).isEmpty {
            let lines = raw.components(separatedBy: "\n")
            let termTty = lines.indices.contains(0) ? lines[0].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let termPid = lines.indices.contains(1) ? Int32(lines[1].trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            let termWdr = lines.indices.contains(2) ? lines[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let termName = lines.indices.contains(3) ? lines[3].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : ""

            if let effectiveTty, !effectiveTty.isEmpty, !termTty.isEmpty {
                return termTty == effectiveTty
            }
            if let cliPid = session.cliPid, let termPid, isPid(cliPid, sameOrDescendantOf: termPid) {
                return true
            }
            if let normalizedCwd, !termWdr.isEmpty {
                let normWdr = normalizePath(termWdr)
                return normWdr == normalizedCwd || normWdr.hasPrefix(normalizedCwd + "/")
            }
            if !termName.isEmpty {
                if let dirName, !dirName.isEmpty, termName.contains(dirName) { return true }
                if let sessionTitle, !sessionTitle.isEmpty, termName.contains(sessionTitle) { return true }
            }
            return false
        }

        // Fallback for older Ghostty builds or when AppleEvents are unavailable: check AXDocument & AXTitle.
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.bundleIdentifier?.lowercased() == "com.mitchellh.ghostty" {
            let attrs = focusedWindowAttributes(for: frontApp.processIdentifier)
            if let doc = attrs.documentPath, !doc.isEmpty, let normalizedCwd {
                let normDoc = normalizePath(doc)
                return normDoc == normalizedCwd || normDoc.hasPrefix(normalizedCwd + "/")
            }
            if let title = attrs.title?.lowercased(), !title.isEmpty {
                if let dirName, !dirName.isEmpty, title.contains(dirName) { return true }
                if let sessionTitle, !sessionTitle.isEmpty, title.contains(sessionTitle) { return true }
            }
        }
        return false
    }

    // MARK: - Terminal.app

    /// Check if Terminal.app's selected tab has the matching TTY.
    private static func isTerminalAppTabActive(_ session: SessionSnapshot) -> Bool {
        if let tty = session.ttyPath, !tty.isEmpty {
            let escaped = escapeAppleScript(tty)
            let script = """
            tell application "Terminal"
                try
                    if tty of selected tab of front window is "\(escaped)" then return "true"
                end try
                return "false"
            end tell
            """
            return runAppleScriptSync(script)?.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
        }
        // No TTY — can't precisely identify tab, prefer showing notification
        return false
    }

    // MARK: - WezTerm-family (WezTerm + Kaku)

    /// Check if WezTerm's active pane matches by pane id, TTY, or CWD.
    private static func isWezTermTabActive(_ session: SessionSnapshot) -> Bool {
        isWeztermFamilyTabActive(
            session: session,
            cliName: "wezterm",
            extraBinaryPaths: [
                "/Applications/WezTerm.app/Contents/MacOS/wezterm",
                NSHomeDirectory() + "/Applications/WezTerm.app/Contents/MacOS/wezterm",
            ]
        )
    }

    /// Check if Kaku's active pane matches. Kaku is a WezTerm fork (bundle id `fun.tw93.kaku`)
    /// that exposes the same `cli list --format json` shape.
    private static func isKakuTabActive(_ session: SessionSnapshot) -> Bool {
        isWeztermFamilyTabActive(
            session: session,
            cliName: "kaku",
            extraBinaryPaths: [
                "/Applications/Kaku.app/Contents/MacOS/kaku",
                NSHomeDirectory() + "/Applications/Kaku.app/Contents/MacOS/kaku",
            ]
        )
    }

    /// Shared WezTerm-family active-pane detection. Match precedence:
    ///   1. `weztermPaneId` (captured by bridge from `WEZTERM_PANE` env) — exact id match
    ///   2. cliPid-resolved/session TTY → pane tty_name
    ///   3. session CWD → pane cwd (with `file://` prefix tolerance)
    private static func isWeztermFamilyTabActive(
        session: SessionSnapshot,
        cliName: String,
        extraBinaryPaths: [String]
    ) -> Bool {
        guard let bin = findBinary(cliName, extraPaths: extraBinaryPaths) else { return false }
        guard let json = runProcess(bin, args: ["cli", "list", "--format", "json"]),
              let panes = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return false }

        guard let activePane = panes.first(where: { ($0["is_active"] as? Bool) == true }) else { return false }

        // 1) Exact pane id match (most precise — survives multi-tab renames)
        if let pid = session.weztermPaneId,
           let paneIdInt = Int(pid),
           let activePaneId = activePane["pane_id"] as? Int {
            return paneIdInt == activePaneId
        }

        // 2) TTY match. Prefer ps-resolved TTY when hook capture only saw /dev/tty.
        let processTty = session.cliPid.flatMap(ProcessRunner.ttyForPid)
        let candidateTtys = [processTty, session.ttyPath]
            .compactMap { $0 }
            .filter { !$0.isEmpty && $0 != "/dev/tty" }
        if let paneTty = activePane["tty_name"] as? String,
           candidateTtys.contains(paneTty) {
            return true
        }

        // 3) CWD match (file:// tolerant)
        if let cwd = session.cwd,
           let paneCwd = activePane["cwd"] as? String {
            if paneCwd == cwd || paneCwd == "file://" + cwd { return true }
        }

        return false
    }

    // MARK: - Zellij

    /// Check if the given Zellij pane is the currently focused pane in its tab.
    /// Strategy: query `zellij action list-panes --json --tab` for the pane's tab,
    /// then match against the pane that has `is_focused == true`.
    private static func isZellijPaneActive(paneId: String, sessionName: String?) -> Bool {
        guard let bin = findBinary("zellij", extraPaths: [
            NSHomeDirectory() + "/.local/bin/zellij",
        ]) else { return false }

        // ZELLIJ_PANE_ID may be "N" or "terminal_N" — see TerminalActivator.parseZellijPaneId.
        guard let paneIdInt = TerminalActivator.parseZellijPaneId(paneId) else { return false }

        var args: [String] = []
        if let sessionName, !sessionName.isEmpty {
            args += ["--session", sessionName]
        }
        args += ["action", "list-panes", "--json", "--tab"]

        guard let listJSON = runProcess(bin, args: args) else { return false }

        // Zellij prints either `[ {pane}, ... ]` or `{tabIndex: [ {pane}, ... ]}` depending
        // on version; flatten to a single pane list.
        let parsed = try? JSONSerialization.jsonObject(with: listJSON)
        let panes: [[String: Any]] = {
            if let arr = parsed as? [[String: Any]] { return arr }
            if let dict = parsed as? [String: [[String: Any]]] {
                return dict.values.flatMap { $0 }
            }
            return []
        }()

        // Locate our pane by id, check its is_focused (or fallback to active).
        guard let pane = panes.first(where: { ($0["id"] as? Int) == paneIdInt }) else { return false }
        if let focused = pane["is_focused"] as? Bool { return focused }
        if let active = pane["is_active"] as? Bool { return active }
        return false
    }

    // MARK: - kitty

    /// Check if kitty's focused window matches by window ID or CWD.
    private static func isKittyWindowActive(_ session: SessionSnapshot) -> Bool {
        guard let bin = findBinary("kitten") else { return false }
        guard let json = runProcess(bin, args: ["@", "ls"]),
              let osTabs = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return false }

        // Find the focused window across all OS windows
        for osWindow in osTabs {
            let isFocused = (osWindow["is_focused"] as? Bool) == true
            guard isFocused, let tabs = osWindow["tabs"] as? [[String: Any]] else { continue }
            for tab in tabs {
                let isActive = (tab["is_focused"] as? Bool) == true
                guard isActive, let windows = tab["windows"] as? [[String: Any]] else { continue }
                for window in windows {
                    let winFocused = (window["is_focused"] as? Bool) == true
                    guard winFocused else { continue }

                    // Match by window ID (precise)
                    if let wid = session.kittyWindowId,
                       let winId = window["id"] as? Int,
                       "\(winId)" == wid { return true }

                    return false
                }
            }
        }
        return false
    }

    // MARK: - tmux

    /// Check if the tmux pane is the currently active one.
    private static func isTmuxPaneActive(_ pane: String) -> Bool {
        guard let bin = findBinary("tmux") else { return false }

        // Get the currently active pane
        guard let data = runProcess(bin, args: ["display-message", "-p", "#{session_name}:#{window_index}.#{pane_index}"]),
              let activePaneId = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !activePaneId.isEmpty else { return false }

        // The stored pane might be %N format; convert via list-panes
        guard let listData = runProcess(bin, args: ["list-panes", "-a", "-F", "#{pane_id} #{session_name}:#{window_index}.#{pane_index}"]),
              let listStr = String(data: listData, encoding: .utf8) else { return pane == activePaneId }

        for line in listStr.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, String(parts[0]) == pane {
                return String(parts[1]) == activePaneId
            }
        }

        return pane == activePaneId
    }

    // MARK: - Helpers

    private static func escapeAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Run AppleScript synchronously on the calling (background) thread and
    /// return its result as text; nil when it fails. Out of process instead of
    /// NSAppleScript, which is main-thread-only — see AppleScriptRunner. Capped
    /// at 5 s like the CLI probes below: an unanswered check reads as "not
    /// visible", which shows the notification rather than swallowing it.
    private static func runAppleScriptSync(_ source: String) -> String? {
        AppleScriptRunner.current.evaluate(source, 5)
    }

    private static func findBinary(_ name: String, extraPaths: [String] = []) -> String? {
        let paths = extraPaths + [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    private static func runProcess(_ path: String, args: [String]) -> Data? {
        // 5s cap — visibility checks fire from the main thread (NotchPanelView,
        // PanelWindowController) and a stuck osascript would stutter the UI.
        ProcessRunner.run(path: path, args: args, timeout: 5)
    }
}
