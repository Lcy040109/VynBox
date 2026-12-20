import Foundation

/// In-memory fixtures only. Never authorize or write the host's preferences.
@main
struct SystemProxyCheck {
    static func main() throws {
        let wifi: ProxySettings = [
            "HTTPEnable": 1, "HTTPProxy": "office.invalid", "HTTPPort": 3128,
            "ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "https://example.invalid",
            "ExceptionsList": ["test.invalid"], "Unknown": "untouched"
        ]
        let current: [String: ProxySettings] = ["wifi": wifi, "cable": ["SOCKSEnable": 0]]
        let initial = try ProxyPlan(current, active: ["wifi"], history: [:], target: nil)
        precondition(initial.writes.isEmpty && initial.history.isEmpty)
        let target = try ProxyPlan.target(port: 7890, bypass: ["localhost"])
        precondition((try? ProxyPlan.target(port: 0, bypass: [])) == nil)
        precondition((try? ProxyPlan.target(port: 65536, bypass: [])) == nil)
        precondition((try? ProxyPlan(current, active: [], history: [:], target: target)) == nil)
        let protected = ["wifi": ["HTTPUser": "fixture"]]
        precondition((try? ProxyPlan(protected, active: ["wifi"], history: [:], target: target)) == nil)
        let start = try ProxyPlan(current, active: ["wifi"], history: [:], target: target)
        precondition(start.writes.count == 1)
        var applied = start.writes["wifi"]!
        precondition(applied["HTTPProxy"] as? String == "127.0.0.1")
        precondition(applied["ProxyAutoConfigEnable"] as? Int == 0)
        precondition(applied["Unknown"] as? String == "untouched")
        precondition(start.history["wifi"]?["original"]?["ProxyAutoConfigURLString"] == nil)
        let live = current.merging(start.writes) { _, new in new }
        let wake = try ProxyPlan(live, active: ["wifi"], history: start.history, target: target)
        precondition(wake.writes.isEmpty)
        let moved = try ProxyPlan(live, active: ["cable"], history: start.history, target: target)
        precondition(NSDictionary(dictionary: moved.writes["wifi"]!).isEqual(to: wifi))
        precondition(moved.writes["cable"]?["SOCKSPort"] as? Int == 7890)
        let changed = try ProxyPlan.target(port: 8080, bypass: [])
        let updated = try ProxyPlan(live, active: ["wifi"], history: start.history, target: changed)
        let restored = try ProxyPlan(updated.writes, active: [], history: updated.history, target: nil)
        precondition(NSDictionary(dictionary: restored.writes["wifi"]!).isEqual(to: wifi))
        let interrupted = try ProxyPlan(live, active: [], history: updated.pending, target: nil)
        precondition(NSDictionary(dictionary: interrupted.writes["wifi"]!).isEqual(to: wifi))
        applied["HTTPProxy"] = "new.invalid"
        applied["ExceptionsList"] = ["mine.invalid"]
        let manual = ["wifi": applied]
        let conflict = try? ProxyPlan(manual, active: ["wifi"], history: start.history, target: target)
        precondition(conflict == nil)
        let stop = try ProxyPlan(manual, active: [], history: start.history, target: nil)
        precondition(stop.writes["wifi"]?["HTTPProxy"] as? String == "new.invalid")
        precondition(stop.writes["wifi"]?["ExceptionsList"] as? [String] == ["mine.invalid"])
        precondition(stop.writes["wifi"]?["HTTPSProxy"] == nil)
        precondition(stop.history.isEmpty)
        let removed = try ProxyPlan([:], active: [], history: start.history, target: nil)
        precondition(removed.history.isEmpty && removed.writes.isEmpty)
        print("macOS system proxy ownership checks passed")
    }
}
