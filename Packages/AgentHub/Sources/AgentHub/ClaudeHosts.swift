import AppKit
import CodeIslandCore
import Darwin

/// Every Claude Desktop on this Mac, not only the one in /Applications: a second account often runs in a copy of the app with a bundle
/// id of its own. What all of them share is that they open `claude://` links.
enum ClaudeDesktopApp {
    static func isInstance(_ bundleId: String?) -> Bool {
        guard let id = bundleId?.lowercased(), !id.isEmpty else { return false }
        if id == AppState.claudeDesktopBundleId { return true }
        lock.lock()
        defer { lock.unlock() }
        if let known = answers[id] { return known }
        guard let schemes = urlSchemes(id) else { return false }   // not found (yet): ask again next time
        let answer = schemes.contains("claude")
        answers[id] = answer
        return answer
    }

    /// The Claude Desktop that runs `session`; the original one when the session does not say.
    static func bundleId(for session: SessionSnapshot) -> String {
        guard let id = session.termBundleId, isInstance(id) else { return AppState.claudeDesktopBundleId }
        return id
    }

    /// A Code-tab session of any Claude Desktop. A session that carries a Desktop id but names another host only inherited the id.
    static func isCodeSession(_ session: SessionSnapshot) -> Bool {
        session.claudeDesktopSessionId != nil && (session.termBundleId == nil || isInstance(session.termBundleId))
    }

    private static let lock = NSLock()
    private static var answers: [String: Bool] = [:]
    /// The URL schemes an app declares, nil when there is no such app. Tests swap it.
    static var urlSchemes: (String) -> Set<String>? = { id in
        guard let url = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.bundleURL
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              let info = Bundle(url: url)?.infoDictionary else { return nil }
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        return Set(types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.map { $0.lowercased() })
    }
}

/// The app a command-line agent runs in, found through its parent processes.
enum HostProcess {
    /// The nearest ancestor of `pid` that is an app with a Dock icon. Nil for a detached process (a tmux server, a daemon).
    static func owningApp(of pid: pid_t) -> String? {
        TerminalActivator.ancestorPids(of: pid, limit: 24).lazy
            .compactMap { NSRunningApplication(processIdentifier: $0) }
            .first { $0.activationPolicy == .regular }?
            .bundleIdentifier
    }

    /// `session` with its host filled in when its environment did not carry it, whichever agent it is.
    static func resolvingHost(
        _ session: SessionSnapshot, owningApp: (pid_t) -> String? = { HostProcess.owningApp(of: $0) }
    ) -> SessionSnapshot {
        guard !session.isRemote, session.hostHarness == nil,
              session.termBundleId?.isEmpty ?? true, let pid = session.cliPid, let app = owningApp(pid) else { return session }
        var resolved = session
        resolved.termBundleId = app
        return resolved
    }
}

/// Which app was in front, and since when. Claude Desktop's focus stamps carry a time but not which Claude Desktop made them, and tools
/// that share sessions between accounts copy them from one to the other; the app in front at that time is the one.
final class FrontAppLog: @unchecked Sendable {
    static let shared = FrontAppLog()

    private let lock = NSLock()
    private var changes: [(at: Int64, app: String)] = []
    private var observer: NSObjectProtocol?

    /// - `onChange`: called on every switch, with the app that is now in front.
    @MainActor
    func start(onChange: @escaping @Sendable () -> Void) {
        guard observer == nil else { return }
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier { record(front) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.record(app?.bundleIdentifier ?? "")
            onChange()
        }
    }

    func record(_ app: String, at time: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        lock.lock()
        defer { lock.unlock() }
        changes.append((time, app.lowercased()))
        if changes.count > 500 { changes.removeFirst(changes.count - 500) }
    }

    /// The app in front at `time` (milliseconds); nil when that is not known: before the log begins, or within `slack` before a switch,
    /// since the notice of a switch can come about a second after the stamp it caused (measured).
    func app(at time: Int64, slack: Int64 = 1500) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = changes.lastIndex(where: { $0.at <= time }) else { return nil }
        if index + 1 < changes.count, changes[index + 1].at - time <= slack { return nil }
        return changes[index].app
    }
}
