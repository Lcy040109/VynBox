import Foundation
import Network
import Security
import SystemConfiguration

typealias ProxySettings = [String: Any]
typealias ProxyHistory = [String: [String: ProxySettings]]

private enum ProxyFailure: Error {
    case invalid, permission, noService, conflict, keychain, write
}

/// Compare-and-restore at the level of a proxy endpoint, not the entire service.
/// PAC URLs, account names, third-party keys and passwords never enter the journal.
struct ProxyPlan {
    private static let groups = ["HTTP", "HTTPS", "SOCKS"].map {
        [$0 + "Enable", $0 + "Proxy", $0 + "Port"]
    } + [["ProxyAutoConfigEnable"], ["ProxyAutoDiscoveryEnable"], ["ExceptionsList"]]
    private static let fields = Set(groups.flatMap { $0 })

    private(set) var writes: [String: ProxySettings] = [:]
    private(set) var history: ProxyHistory = [:]
    private(set) var pending: ProxyHistory

    static func target(port: Int, bypass: [String]) throws -> ProxySettings {
        guard (1...65535).contains(port), bypass.count <= 4096,
              bypass.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1024 && !$0.contains("\0") })
        else { throw ProxyFailure.invalid }
        var result: ProxySettings = [
            "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0
        ]
        for kind in ["HTTP", "HTTPS", "SOCKS"] {
            result[kind + "Enable"] = 1
            result[kind + "Proxy"] = "127.0.0.1"
            result[kind + "Port"] = port
        }
        if !bypass.isEmpty { result["ExceptionsList"] = bypass }
        return result
    }

    init(_ current: [String: ProxySettings], active: Set<String>,
         history previous: ProxyHistory, target: ProxySettings?) throws {
        pending = previous
        if target != nil && active.isEmpty { throw ProxyFailure.noService }
        let required = target == nil ? Set<String>() : active
        for id in required.union(previous.keys) {
            // A removed network service must not prevent recovery of surviving ones.
            guard let live = current[id] else {
                if required.contains(id) { throw ProxyFailure.noService }
                continue
            }
            let record = previous[id]
            let controlled = live.filter { Self.fields.contains($0.key) }
            let original = record?["original"] ?? controlled
            var next = live
            if required.contains(id), let target = target {
                guard !Self.hasAuthentication(live) else { throw ProxyFailure.conflict }
                let owned = record == nil || Self.matches(record?["applied"], controlled)
                    || Self.matches(record?["previous"], controlled)
                guard owned else { throw ProxyFailure.conflict }
                for key in Self.fields { next[key] = target[key] }
                history[id] = ["original": original, "applied": target]
                pending[id] = ["original": original, "applied": target, "previous": controlled]
            } else if let record = record {
                guard let owned = record["applied"] else { throw ProxyFailure.invalid }
                Self.restore(&next, from: original, owned: owned, previous: record["previous"])
            }
            if !Self.matches(next, live) { writes[id] = next }
        }
    }

    private static func hasAuthentication(_ live: ProxySettings) -> Bool {
        live.keys.contains { key in
            let name = key.lowercased()
            return name.contains("user") || name.contains("password") || name.contains("auth")
        }
    }

    private static func matches(_ known: ProxySettings?, _ other: ProxySettings) -> Bool {
        guard let known = known else { return false }
        return NSDictionary(dictionary: known).isEqual(to: other)
    }

    private static func restore(_ live: inout ProxySettings, from original: ProxySettings,
                                owned: ProxySettings, previous: ProxySettings?) {
        for group in groups {
            let existing = live.filter { group.contains($0.key) }
            let applied = owned.filter { group.contains($0.key) }
            // An interrupted commit can leave either generation active.
            let prior = previous?.filter { group.contains($0.key) }
            if matches(existing, applied) || matches(prior, existing) {
                for key in group { live[key] = original[key] }
            }
        }
    }
}

/// Store a small binary plist in the login Keychain, never a plaintext preferences file.
private struct ProxyJournal {
    private let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.vynbox.client.system-proxy",
        kSecAttrAccount as String: "recovery-v1",
        kSecAttrSynchronizable as String: false
    ]

    func load() throws -> ProxyHistory {
        var query = key
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecItemNotFound { return [:] }
        guard result == errSecSuccess, let data = value as? Data,
              let map = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? ProxyHistory else { throw ProxyFailure.keychain }
        return map
    }

    func save(_ history: ProxyHistory) throws {
        if history.isEmpty {
            let result = SecItemDelete(key as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else {
                throw ProxyFailure.keychain
            }
            return
        }
        let data = try PropertyListSerialization.data(fromPropertyList: history, format: .binary, options: 0)
        let patch = [kSecValueData as String: data]
        var result = SecItemUpdate(key as CFDictionary, patch as CFDictionary)
        if result == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = data
            result = SecItemAdd(item as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw ProxyFailure.keychain }
    }
}

/// All settings, including recovery after a crash, are serialized off the UI thread.
final class SystemProxy {
    private let queue = DispatchQueue(label: "com.vynbox.client.system-proxy")
    private let journal = ProxyJournal()
    private let monitor = NWPathMonitor()
    private var desired: ProxySettings?
    private var scheduled: DispatchWorkItem?
    private let onError: () -> Void

    init(onError: @escaping () -> Void) {
        self.onError = onError
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied { self?.refresh() }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }

    func refresh() {
        queue.async {
            guard self.desired != nil else { return }
            self.scheduled?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, let target = self.desired else { return }
                do {
                    try self.update(target)
                } catch {
                    self.desired = nil
                    DispatchQueue.main.async { self.onError() }
                }
            }
            self.scheduled = work
            self.queue.asyncAfter(deadline: .now() + .seconds(1), execute: work)
        }
    }

    func set(port: Int?, bypass: [String], completion: @escaping (Bool) -> Void) {
        queue.async {
            self.scheduled?.cancel()
            self.desired = nil
            do {
                let target = try port.map { try ProxyPlan.target(port: $0, bypass: bypass) }
                try self.update(target)
                self.desired = target
                DispatchQueue.main.async { completion(true) }
            } catch {
                DispatchQueue.main.async { completion(false) }
            }
        }
    }

    private func update(_ target: ProxySettings?) throws {
        // Startup/stop with no ownership must never modify other apps' settings.
        if target == nil, try journal.load().isEmpty { return }
        var auth: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &auth) == errAuthorizationSuccess,
              let ref = auth else { throw ProxyFailure.permission }
        defer { AuthorizationFree(ref, []) }
        guard let prefs = SCPreferencesCreateWithAuthorization(nil, "VynBox" as CFString, nil, ref),
              SCPreferencesLock(prefs, false) else { throw ProxyFailure.permission }
        defer { SCPreferencesUnlock(prefs) }
        let active = target == nil ? Set<String>() : primaryServices()
        let services = try protocols(prefs, active: active)
        let configs = services.mapValues {
            (SCNetworkProtocolGetConfiguration($0) as? ProxySettings) ?? [:]
        }
        let prior = try journal.load()
        let plan = try ProxyPlan(configs, active: active, history: prior, target: target)
        if plan.writes.isEmpty {
            if !NSDictionary(dictionary: prior).isEqual(to: plan.history) {
                try journal.save(plan.history)
            }
            return
        }
        try Self.stage(plan.writes, in: services)
        try journal.save(plan.pending)
        guard SCPreferencesCommitChanges(prefs) else {
            try journal.save(prior)
            throw ProxyFailure.write
        }
        guard SCPreferencesApplyChanges(prefs) else {
            let rollback = configs.filter { plan.writes[$0.key] != nil }
            try Self.stage(rollback, in: services)
            if SCPreferencesCommitChanges(prefs) && SCPreferencesApplyChanges(prefs) {
                try journal.save(prior)
            }
            throw ProxyFailure.write
        }
        try journal.save(plan.history)
    }

    private static func stage(_ changes: [String: ProxySettings],
                              in services: [String: SCNetworkProtocol]) throws {
        for (id, config) in changes {
            guard let service = services[id],
                  SCNetworkProtocolSetConfiguration(service, config as CFDictionary)
            else { throw ProxyFailure.write }
        }
    }

    private func protocols(_ prefs: SCPreferences, active: Set<String>) throws -> [String: SCNetworkProtocol] {
        guard let all = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService]
        else { throw ProxyFailure.noService }
        var result: [String: SCNetworkProtocol] = [:]
        for service in all {
            guard let id = SCNetworkServiceGetServiceID(service),
                  let item = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies)
            else { continue }
            if active.contains(id as String) {
                guard SCNetworkServiceGetEnabled(service), SCNetworkProtocolGetEnabled(item),
                      let interface = SCNetworkServiceGetInterface(service),
                      let type = SCNetworkInterfaceGetInterfaceType(interface),
                      CFEqual(type, kSCNetworkInterfaceTypeIEEE80211)
                        || CFEqual(type, kSCNetworkInterfaceTypeEthernet)
                else { throw ProxyFailure.noService }
            }
            result[id as String] = item
        }
        return result
    }

    private func primaryServices() -> Set<String> {
        guard let store = SCDynamicStoreCreate(nil, "VynBox" as CFString, nil, nil) else { return [] }
        return Set(["IPv4", "IPv6"].compactMap { family in
            let key = "State:/Network/Global/" + family
            let info = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
            return info?["PrimaryService"] as? String
        })
    }
}
