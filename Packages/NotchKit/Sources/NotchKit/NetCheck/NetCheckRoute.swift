import Foundation
import SystemConfiguration

/// One proxy the Mac is set to use (System Settings → Network → Proxies).
public struct ProxySetting: Sendable, Equatable {
    public enum Kind: String, Sendable { case http, https, socks, autoConfig, autoDiscovery }

    public var kind: Kind
    public var host: String?
    public var port: Int?
    /// The PAC file address, for `autoConfig`.
    public var url: String?

    public init(kind: Kind, host: String? = nil, port: Int? = nil, url: String? = nil) {
        self.kind = kind
        self.host = host
        self.port = port
        self.url = url
    }
}

/// A network interface, reduced to what tells a tunnel from an ordinary one.
public struct InterfaceInfo: Sendable, Equatable {
    public var name: String
    public var ipv4: String?

    public init(name: String, ipv4: String? = nil) {
        self.name = name
        self.ipv4 = ipv4
    }
}

/// How this Mac's traffic is set up to leave: the proxies it is told to use, the interface the default route takes, and any tunnel
/// (VPN, TUN-mode proxy) that is up. It is read from the system, never sent anywhere, and explains why Cove can see something a
/// browser with its own proxy does not.
public struct RouteInfo: Sendable, Equatable {
    public var proxies: [ProxySetting]
    /// The interface of the default route (`en0`, or `utun4` when a tunnel takes everything).
    public var primaryInterface: String?
    /// Tunnel interfaces that are up and carry an IPv4 address (`utun4` and the like).
    public var tunnels: [InterfaceInfo]

    public init(proxies: [ProxySetting] = [], primaryInterface: String? = nil, tunnels: [InterfaceInfo] = []) {
        self.proxies = proxies
        self.primaryInterface = primaryInterface
        self.tunnels = tunnels
    }

    public var hasProxy: Bool { !proxies.isEmpty }
    public var hasTunnel: Bool { !tunnels.isEmpty }
    /// The default route already goes into a tunnel.
    public var defaultRouteIsTunnel: Bool {
        guard let primary = primaryInterface else { return false }
        return Self.isTunnelName(primary)
    }

    static func isTunnelName(_ name: String) -> Bool {
        ["utun", "ppp", "ipsec", "tun", "tap", "wg"].contains { name.hasPrefix($0) }
    }

    /// The proxies as `CFNetworkCopySystemProxySettings` / `SCDynamicStoreCopyProxies` report them.
    public static func parse(proxies settings: [String: Any], primaryInterface: String?, interfaces: [InterfaceInfo]) -> RouteInfo {
        func flag(_ key: String) -> Bool { (settings[key] as? Int ?? (settings[key] as? NSNumber)?.intValue ?? 0) != 0 }
        func text(_ key: String) -> String? { (settings[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func number(_ key: String) -> Int? { settings[key] as? Int ?? (settings[key] as? NSNumber)?.intValue }

        var found: [ProxySetting] = []
        if flag("HTTPEnable") { found.append(ProxySetting(kind: .http, host: text("HTTPProxy"), port: number("HTTPPort"))) }
        if flag("HTTPSEnable") { found.append(ProxySetting(kind: .https, host: text("HTTPSProxy"), port: number("HTTPSPort"))) }
        if flag("SOCKSEnable") { found.append(ProxySetting(kind: .socks, host: text("SOCKSProxy"), port: number("SOCKSPort"))) }
        if flag("ProxyAutoConfigEnable") { found.append(ProxySetting(kind: .autoConfig, url: text("ProxyAutoConfigURLString"))) }
        if flag("ProxyAutoDiscoveryEnable") { found.append(ProxySetting(kind: .autoDiscovery)) }

        let tunnels = interfaces.filter { isTunnelName($0.name) && $0.ipv4 != nil }
        return RouteInfo(proxies: found, primaryInterface: primaryInterface, tunnels: tunnels)
    }

    /// Whether an address is in `198.18.0.0/15`, the range proxies such as Clash and Surge hand out as fake answers to DNS so that
    /// they can take over the connection. Seeing it as a host's address means a proxy is in the way.
    public static func isFakeIP(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 198 && (parts[1] == 18 || parts[1] == 19)
    }
}

/// Reads `RouteInfo` from the running system.
public enum SystemRoute {
    public static func read() -> RouteInfo {
        let store = SCDynamicStoreCreate(nil, "Cove" as CFString, nil, nil)
        let proxies = (store.flatMap { SCDynamicStoreCopyProxies($0) } as? [String: Any]) ?? [:]
        var primary: String?
        if let store, let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] {
            primary = global["PrimaryInterface"] as? String
        }
        return RouteInfo.parse(proxies: proxies, primaryInterface: primary, interfaces: interfaces())
    }

    /// Interfaces that are up, with their IPv4 address.
    static func interfaces() -> [InterfaceInfo] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var byName: [String: String?] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                byName[name] = String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        return byName.map { InterfaceInfo(name: $0.key, ipv4: $0.value) }.sorted { $0.name < $1.name }
    }
}
