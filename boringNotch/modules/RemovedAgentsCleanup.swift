//
//  RemovedAgentsCleanup.swift
//  boringNotch
//
//  Takes the hooks and plugins of the removed Agents feature out of other tools' configs. Runs while `~/.codeisland`
//  exists; that folder goes last, once no config refers to it.
//

import Foundation

struct RemovedAgentsCleanup {
    let home: String
    var environment: [String: String] = [:]
    /// Config roots and hook files the user had registered in the Agents settings.
    var claudeDirs: [String] = []
    var codexDirs: [String] = []
    var grokDirs: [String] = []
    var customConfigs: [String] = []

    private static let markers = ["codeisland-bridge", "codeisland-hook.sh", "codeisland-plugin", "plugins/codeisland.js"]
    private static func isOurs(_ text: String) -> Bool { markers.contains(where: text.contains) }

    private var files: FileManager { .default }

    static func runIfNeeded() {
        let home = NSHomeDirectory()
        // The standalone CodeIsland app installs the same hooks under the same names; they are its own then.
        guard !["/Applications", home + "/Applications"].contains(where: {
            FileManager.default.fileExists(atPath: $0 + "/CodeIsland.app")
        }) else { return }
        let defaults = UserDefaults.standard
        var cleanup = RemovedAgentsCleanup(home: home, environment: ProcessInfo.processInfo.environment)
        func list(_ key: String) -> [[String: Any]] {
            let data = defaults.data(forKey: key) ?? Data((defaults.string(forKey: key) ?? "").utf8)
            return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        }
        func dirs(_ cli: String) -> [String] {
            list("extra_config_dirs_v1").filter { $0["cli"] as? String == cli }.compactMap { $0["path"] as? String }
        }
        cleanup.claudeDirs = dirs("claude") + [defaults.string(forKey: "claude_config_dir")].compactMap { $0 }
        cleanup.codexDirs = dirs("codex")
        cleanup.grokDirs = dirs("grok")
        cleanup.customConfigs = list("custom_cli_configs_v1").compactMap { $0["configPath"] as? String }
        cleanup.run()
    }

    func run() {
        let support = home + "/.codeisland"
        guard files.fileExists(atPath: support) else { return }

        func absolute(_ path: String) -> String {
            if path.hasPrefix("/") { return path }
            if path.hasPrefix("~/") { return home + path.dropFirst(1) }
            return home + "/" + path
        }
        func roots(_ key: String, _ defaults: [String], _ extra: [String]) -> [String] {
            (defaults + [environment[key]].compactMap { $0 } + extra).filter { !$0.isEmpty }.map(absolute)
        }
        let claude = roots("CLAUDE_CONFIG_DIR", [".claude", ".config/claude", ".config/claude-code"], claudeDirs)
        let codex = roots("CODEX_HOME", [".codex"], codexDirs)
        let grok = roots("GROK_HOME", [".grok"], grokDirs)
        let minimax = roots("MINIMAX_DATA_DIR", [".minimax"], [environment["MAVIS_DATA_DIR"]].compactMap { $0 })

        let shared = [
            ".gemini/settings.json", ".gemini/config/hooks.json", ".cursor/hooks.json", ".trae/hooks.json", ".trae-cn/hooks.json",
            ".trae/traecli.yaml", ".trae/cli/hooks.json", ".qoder/settings.json", ".qoder-cn/settings.json",
            ".qoderwork/settings.json", ".factory/settings.json", ".codebuddy/settings.json", ".codybuddycn/settings.json",
            ".stepfun/settings.json", ".antigravity/settings.json", ".workbuddy/settings.json", ".hermes/config.yaml",
            ".qwen/settings.json", ".kimi-code/config.toml", ".kimi/config.toml", ".zcode/cli/config.json",
            ".openclaw/openclaw.json", ".config/opencode/opencode.json", ".config/opencode/opencode.jsonc",
            ".config/opencode/config.json", ".config/mimocode/config.json",
        ].map(absolute) + claude.map { $0 + "/settings.json" } + codex.map { $0 + "/hooks.json" } + customConfigs.map(absolute)

        var clean = true
        for path in shared { clean = strip(path) && clean }

        // Files and plugin folders that were written whole.
        var owned = [
            ".copilot/hooks/codeisland.json", ".kiro/agents/codeisland.json", ".pi/agent/extensions/codeisland.ts",
            ".omp/agent/extensions/codeisland.ts", ".openclaw/codeisland-plugin", ".config/opencode/plugins/codeisland.js",
            ".config/mimocode/plugins/codeisland.js", ".claude/hooks/codeisland-bridge", ".claude/hooks/codeisland-hook.sh",
        ].map(absolute)
        owned += grok.map { $0 + "/hooks/codeisland.json" } + minimax.map { $0 + "/plugins/codeisland" }
        let cline = absolute("Documents/Cline/Hooks")
        for name in (try? files.contentsOfDirectory(atPath: cline)) ?? [] {
            let path = cline + "/" + name
            if let text = try? String(contentsOfFile: path, encoding: .utf8), Self.isOurs(text) { owned.append(path) }
        }
        for path in owned where files.fileExists(atPath: path) {
            do { try files.removeItem(atPath: path) } catch { clean = false }
        }

        if clean { try? files.removeItem(atPath: support) }
    }

    /// Removes our entries from one config. False when the file still refers to us, so the next launch tries again.
    private func strip(_ path: String) -> Bool {
        guard files.fileExists(atPath: path) else { return true }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        guard Self.isOurs(text) else { return true }
        let result: String?
        switch (path as NSString).pathExtension {
        case "toml": result = Self.stripTOML(text)
        case "yaml", "yml": result = Self.stripYAML(text)
        default: result = Self.stripJSON(text)
        }
        guard let result, result != text else { return false }
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let permissions = try? files.attributesOfItem(atPath: target.path)[.posixPermissions]
        do {
            let backup = target.path + ".cove-backup"
            if !files.fileExists(atPath: backup) { try files.copyItem(atPath: target.path, toPath: backup) }
            try Data(result.utf8).write(to: target, options: .atomic)
            if let permissions { try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path) }
        } catch { return false }
        return !Self.isOurs(result)
    }

    // MARK: - TOML and YAML

    /// Drops every `[[hooks]]` table that runs us.
    static func stripTOML(_ text: String) -> String {
        var blocks: [[String]] = [[]]
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("[") { blocks.append([]) }
            blocks[blocks.count - 1].append(line)
        }
        return blocks
            .filter { !($0.first?.trimmingCharacters(in: .whitespaces) == "[[hooks]]" && $0.contains(where: isOurs)) }
            .flatMap { $0 }
            .joined(separator: "\n")
    }

    /// Drops every list item that runs us, then each key that lost its last item that way.
    static func stripYAML(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }
        func isItem(_ line: String) -> Bool { line.drop { $0 == " " }.hasPrefix("- ") }
        func end(ofItemAt start: Int) -> Int {
            var next = start + 1
            while next < lines.count, !lines[next].isEmpty, indent(lines[next]) > indent(lines[start]) { next += 1 }
            return next
        }
        var index = lines.count - 1
        while index >= 0 {
            guard index < lines.count, isItem(lines[index]) else { index -= 1; continue }
            let stop = end(ofItemAt: index)
            // A nested list inside the item is handled as part of the outermost item that holds our command.
            guard lines[index..<stop].contains(where: isOurs) else { index -= 1; continue }
            let depth = indent(lines[index])
            lines.removeSubrange(index..<stop)
            var key = index - 1
            while key >= 0, lines[key].trimmingCharacters(in: .whitespaces).hasSuffix(":"), indent(lines[key]) <= depth {
                let hasChild = key + 1 < lines.count && !lines[key + 1].isEmpty
                    && (indent(lines[key + 1]) > indent(lines[key])
                        || (indent(lines[key + 1]) == indent(lines[key]) && isItem(lines[key + 1])))
                if hasChild { break }
                lines.remove(at: key)
                key -= 1
            }
            index -= 1
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - JSON

    private struct Node {
        enum Kind {
            case object([(key: String, start: Int, value: Node)])
            case array([Node])
            case string(String)
            case other
        }
        var start: Int
        var end: Int
        var kind: Kind
    }

    private struct Parser {
        let bytes: [UInt8]
        var position = 0

        mutating func skip() {
            while position < bytes.count {
                if [32, 9, 10, 13].contains(bytes[position]) {
                    position += 1
                } else if bytes[position...].starts(with: Array("//".utf8)) {
                    while position < bytes.count, bytes[position] != 10 { position += 1 }
                } else if bytes[position...].starts(with: Array("/*".utf8)) {
                    position += 2
                    while position < bytes.count, !bytes[position...].starts(with: Array("*/".utf8)) { position += 1 }
                    position = min(position + 2, bytes.count)
                } else {
                    return
                }
            }
        }

        mutating func take(_ character: Character) -> Bool {
            skip()
            guard position < bytes.count, bytes[position] == character.asciiValue else { return false }
            position += 1
            return true
        }

        mutating func string() -> String? {
            skip()
            let start = position
            guard take("\"") else { return nil }
            while position < bytes.count, bytes[position] != UInt8(ascii: "\"") {
                position += bytes[position] == UInt8(ascii: "\\") ? 2 : 1
            }
            guard position < bytes.count else { return nil }
            position += 1
            let literal = Data(bytes[start..<position])
            return (try? JSONSerialization.jsonObject(with: literal, options: .fragmentsAllowed)) as? String
        }

        mutating func value() -> Node? {
            skip()
            let start = position
            guard start < bytes.count else { return nil }
            if take("{") {
                var members: [(key: String, start: Int, value: Node)] = []
                while !take("}") {
                    skip()
                    let keyStart = position
                    guard let key = string(), take(":"), let child = value() else { return nil }
                    members.append((key, keyStart, child))
                    _ = take(",")
                }
                return Node(start: start, end: position, kind: .object(members))
            }
            if take("[") {
                var items: [Node] = []
                while !take("]") {
                    guard let child = value() else { return nil }
                    items.append(child)
                    _ = take(",")
                }
                return Node(start: start, end: position, kind: .array(items))
            }
            if bytes[start] == UInt8(ascii: "\"") {
                guard let text = string() else { return nil }
                return Node(start: start, end: position, kind: .string(text))
            }
            while position < bytes.count, !Array(",]} \t\r\n/".utf8).contains(bytes[position]) { position += 1 }
            return position > start ? Node(start: start, end: position, kind: .other) : nil
        }
    }

    /// The config without our entries, everything else byte for byte. Nil when it is not JSON (comments are allowed).
    static func stripJSON(_ text: String) -> String? {
        var parser = Parser(bytes: Array(text.utf8))
        guard let root = parser.value() else { return nil }
        parser.skip()
        guard parser.position == parser.bytes.count else { return nil }
        let bytes = parser.bytes
        let body = rewrite(root, key: "", bytes: bytes).bytes
        return String(decoding: bytes[..<root.start] + body + bytes[root.end...], as: UTF8.self)
    }

    /// An entry that is itself one of our hooks: a plugin reference, or a table whose command runs us.
    private static func isOurEntry(_ node: Node) -> Bool {
        switch node.kind {
        case .string(let text): return isOurs(text)
        case .object(let members):
            return members.contains {
                if case .string(let text) = $0.value.kind { return isOurs(text) }
                return false
            }
        default: return false
        }
    }

    /// `emptied` means nothing but our entries was in there, so whatever holds it drops it too.
    private static func rewrite(_ node: Node, key: String, bytes: [UInt8]) -> (bytes: [UInt8], emptied: Bool) {
        var spans: [(start: Int, end: Int, output: [UInt8]?, name: String)] = []
        switch node.kind {
        case .object(let members):
            for member in members {
                let child = rewrite(member.value, key: member.key, bytes: bytes)
                // OpenClaw keys our plugin by name.
                let dropped = child.emptied || (key == "entries" && member.key == "codeisland")
                let output = dropped ? nil : Array(bytes[member.start..<member.value.start]) + child.bytes
                spans.append((member.start, member.value.end, output, member.key))
            }
        case .array(let items):
            for item in items {
                let child = rewrite(item, key: "", bytes: bytes)
                let dropped = child.emptied || isOurEntry(item)
                spans.append((item.start, item.end, dropped ? nil : child.bytes, ""))
            }
        default:
            return (Array(bytes[node.start..<node.end]), false)
        }
        guard let first = spans.first, let last = spans.last else { return (Array(bytes[node.start..<node.end]), false) }

        let kept = spans.indices.filter { spans[$0].output != nil }
        let brackets = [bytes[node.start], bytes[node.end - 1]]
        if kept.isEmpty { return (brackets, true) }

        var result = Array(bytes[node.start..<first.start])
        for (position, index) in kept.enumerated() {
            // The separator that preceded this entry in the file: comma, newline and indentation.
            if position > 0 { result += bytes[spans[index - 1].end..<spans[index].start] }
            result += spans[index].output ?? []
        }
        result += bytes[last.end..<node.end]

        // A hook group left with only its matcher, or a hooks table left with only its switch, holds nothing.
        let lostHooks = spans.contains { $0.output == nil && ($0.name == "hooks" || $0.name == "events") }
        let onlyShell = kept.allSatisfy { ["matcher", "enabled"].contains(spans[$0].name) }
        return (result, lostHooks && onlyShell)
    }
}
