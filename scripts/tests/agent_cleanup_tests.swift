import Foundation

var failures = 0
func check(_ name: String, _ condition: Bool, _ detail: String = "") {
    if !condition { failures += 1; print("FAIL \(name) \(detail)") }
}
func object(_ text: String) -> NSDictionary? {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? NSDictionary
}

let ours = #"{"type": "command", "command": "~/.codeisland/codeisland-hook.sh", "timeout": 5}"#
let theirs = #"{"type": "command", "command": "~/bin/mine.sh"}"#

// Claude style: our groups go, a shared group keeps the other hook, the rest stays byte for byte.
let claude = """
{
  "model": "opus",
  "hooks": {
    "Stop": [
      {
        "hooks": [\(ours)]
      }
    ],
    "PreToolUse": [
      {"matcher": "Bash", "hooks": [\(theirs), \(ours)]},
      {"matcher": "*", "hooks": [\(ours)]}
    ]
  },
  "theme": "dark"
}

"""
let cleaned = RemovedAgentsCleanup.stripJSON(claude)!
check("claude", object(cleaned) == object(#"{"model":"opus","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[\#(theirs)]}]},"theme":"dark"}"#), cleaned)
check("claude keeps layout", cleaned.hasPrefix("{\n  \"model\": \"opus\",\n  \"hooks\": {\n    \"PreToolUse\"") && cleaned.hasSuffix("},\n  \"theme\": \"dark\"\n}\n"), cleaned)

let onlyOurs = "{\n  \"model\": \"x\",\n  \"hooks\": {\"Stop\": [{\"hooks\": [\(ours)]}]}\n}\n"
check("only ours", RemovedAgentsCleanup.stripJSON(onlyOurs) == "{\n  \"model\": \"x\"\n}\n", RemovedAgentsCleanup.stripJSON(onlyOurs)!)

func expect(_ name: String, _ input: String, _ output: String) {
    let result = RemovedAgentsCleanup.stripJSON(input)
    check(name, result.flatMap(object) == object(output), result ?? "nil")
}
let bridge = "/Users/a/.codeisland/codeisland-bridge --source x"
expect("flat", #"{"version":1,"hooks":{"stop":[{"command":"\#(bridge)"},{"command":"mine"}]}}"#, #"{"version":1,"hooks":{"stop":[{"command":"mine"}]}}"#)
expect("escaped slashes", #"{"hooks":{"stop":[{"command":"\/Users\/a\/.codeisland\/codeisland-bridge"}]},"a":1}"#, #"{"a":1}"#)
expect("antigravity", #"{"codeisland":{"Stop":[{"hooks":[\#(ours)]}]},"other":{"Stop":[]}}"#, #"{"other":{"Stop":[]}}"#)
expect("zcode", #"{"hooks":{"enabled":true,"events":{"Stop":[{"hooks":[{"command":"\#(bridge)"}]}]}},"k":2}"#, #"{"k":2}"#)
expect("openclaw", #"{"plugins":{"load":{"paths":["/a","/Users/a/.openclaw/codeisland-plugin"]},"entries":{"codeisland":{"enabled":true},"b":{}}}}"#,
       #"{"plugins":{"load":{"paths":["/a"]},"entries":{"b":{}}}}"#)
let jsonc = "{\n  // mine\n  \"plugin\": [\"file:///a/plugins/codeisland.js\", \"other\"], /* keep */\n}\n"
check("jsonc", RemovedAgentsCleanup.stripJSON(jsonc) == "{\n  // mine\n  \"plugin\": [\"other\"], /* keep */\n}\n", RemovedAgentsCleanup.stripJSON(jsonc) ?? "nil")
check("broken json", RemovedAgentsCleanup.stripJSON("{\"a\": ") == nil)

let toml = "model = \"k\"\n\n[[hooks]]\nevent = \"Stop\"\ncommand = \"\(bridge)\"\n\n[[hooks]]\nevent = \"Stop\"\ncommand = \"mine\"\n\n[other]\na = 1\n"
check("toml", RemovedAgentsCleanup.stripTOML(toml) == "model = \"k\"\n\n[[hooks]]\nevent = \"Stop\"\ncommand = \"mine\"\n\n[other]\na = 1\n", RemovedAgentsCleanup.stripTOML(toml))

let traecli = "model: x\nhooks:\n- type: command\n  command: '\(bridge)'\n  matchers:\n  - event: stop\n  - event: start\nother: 1\n"
check("traecli", RemovedAgentsCleanup.stripYAML(traecli) == "model: x\nother: 1\n", RemovedAgentsCleanup.stripYAML(traecli))
let hermes = "hooks:\n  pre_tool:\n    - command: \"\(bridge)\"\n      timeout: 5\n  post_tool:\n    - command: mine\n    - command: \"\(bridge)\"\nname: h\n"
check("hermes", RemovedAgentsCleanup.stripYAML(hermes) == "hooks:\n  post_tool:\n    - command: mine\nname: h\n", RemovedAgentsCleanup.stripYAML(hermes))

// The whole run, in a throwaway home.
let files = FileManager.default
let home = NSTemporaryDirectory() + "agent-cleanup-" + UUID().uuidString
func write(_ path: String, _ text: String) {
    let full = home + "/" + path
    try! files.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! text.write(toFile: full, atomically: true, encoding: .utf8)
}
func exists(_ path: String) -> Bool { files.fileExists(atPath: home + "/" + path) }
func read(_ path: String) -> String { (try? String(contentsOfFile: home + "/" + path, encoding: .utf8)) ?? "" }
write(".codeisland/codeisland-hook.sh", "#!/bin/sh\n")
write(".claude/settings.json", claude)
write("work/claude/settings.json", onlyOurs)
write(".copilot/hooks/codeisland.json", "{}")
write("Documents/Cline/Hooks/Stop", "~/.codeisland/codeisland-bridge --source cline")
write("Documents/Cline/Hooks/Mine", "echo")
write(".cursor/hooks.json", "{ codeisland-bridge")

var cleanup = RemovedAgentsCleanup(home: home)
cleanup.claudeDirs = [home + "/work/claude"]
cleanup.run()
check("unreadable config keeps the folder", exists(".codeisland"))
check("backup", read(".claude/settings.json.cove-backup") == claude)
check("primary", !read(".claude/settings.json").contains("codeisland"))
check("extra dir", !read("work/claude/settings.json").contains("codeisland"))
check("owned", !exists(".copilot/hooks/codeisland.json") && !exists("Documents/Cline/Hooks/Stop") && exists("Documents/Cline/Hooks/Mine"))

try! files.removeItem(atPath: home + "/.cursor/hooks.json")
cleanup.run()
check("folder removed", !exists(".codeisland"))
try? files.removeItem(atPath: home)

print(failures == 0 ? "agent cleanup ok" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
