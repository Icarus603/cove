import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print("\(ok ? "ok  " : "FAIL") \(name)")
    if !ok { failures += 1 }
}

let t = Date(timeIntervalSince1970: 1000)
var rule = PlaybackRule()
check("the first source pauses nothing", rule.report("a", isPlaying: true, at: t) == nil)
check("the same source again pauses nothing", rule.report("a", isPlaying: true, at: t + 1) == nil)
check("a newcomer pauses the earlier one", rule.report("b", isPlaying: true, at: t + 2) == "a")
check("a late report from the paused one is ignored", rule.report("a", isPlaying: true, at: t + 2.5) == nil && rule.owner == "b")
check("starting it again later pauses the newcomer", rule.report("a", isPlaying: true, at: t + 10) == "b")
check("a confirmed pause lets it return at once",
      rule.report("b", isPlaying: false, at: t + 10.1) == nil && rule.report("b", isPlaying: true, at: t + 10.2) == "a")
check("a source the user paused is not paused again",
      rule.report("b", isPlaying: false, at: t + 20) == nil && rule.report("c", isPlaying: true, at: t + 21) == nil)
check("a paused report from another source changes nothing", rule.report("a", isPlaying: false, at: t + 22) == nil && rule.owner == "c")
check("an unnamed source is ignored", rule.report("", isPlaying: true, at: t + 23) == nil && rule.owner == "c")
exit(failures == 0 ? 0 : 1)
