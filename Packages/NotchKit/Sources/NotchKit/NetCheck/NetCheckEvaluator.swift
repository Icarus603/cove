import Foundation

// MARK: - The checks

/// The groups the checks fall into; the detail window has one page for each.
public enum CheckCategory: String, Sendable, CaseIterable, Hashable {
    /// Whether Claude lets this connection in at all.
    case access
    /// How the Claude hosts answer: speed and steadiness.
    case connection
    /// What the exit address is and how it looks.
    case address
    case leaks
    /// How this Mac sends its traffic out (proxies, tunnels).
    case route
    case reputation
    case status
}

public enum CheckID: String, Sendable, CaseIterable, Hashable {
    case region, apiAccess, egressConsistency
    case endpointApp, endpointAPI, endpointConsole
    case addressType, proxyFlags, geoAgreement, timezone
    case dns, ipv6, udp
    case route
    case blocklists
    case serviceStatus

    public var category: CheckCategory {
        switch self {
        case .region, .apiAccess, .egressConsistency: return .access
        case .endpointApp, .endpointAPI, .endpointConsole: return .connection
        case .addressType, .proxyFlags, .geoAgreement, .timezone: return .address
        case .dns, .ipv6, .udp: return .leaks
        case .route: return .route
        case .blocklists: return .reputation
        case .serviceStatus: return .status
        }
    }
}

public enum CheckStatus: Sendable, Equatable {
    case pass
    /// Worth knowing, changes nothing.
    case info
    /// Makes Claude more likely to question the connection or to run poorly.
    case warning
    /// Stops Claude working.
    case failure
    /// Could not be checked (a lookup failed, or the thing is not there to check).
    case unavailable

    var rank: Int {
        switch self {
        case .failure: return 4
        case .warning: return 3
        case .info: return 2
        case .pass: return 1
        case .unavailable: return 0
        }
    }
}

/// What one check found, as a plain value. The app turns each into a sentence, and the details behind it are read from the snapshot.
public enum ResultKind: Sendable, Equatable {
    case unknown
    // access
    case regionSupported(country: String)
    case regionUnsupported(country: String)
    case apiAccepted(status: Int)
    case apiRefusedRegion
    case apiChallenged
    case apiUnreachable
    case egressSame
    case egressSplit(web: String, api: String)
    // connection
    case endpointFast(medianMs: Int)
    case endpointChallenged(medianMs: Int)
    case endpointSlow(medianMs: Int)
    case endpointUnsteady(jitterMs: Int)
    case endpointPartial(failed: Int, total: Int)
    case endpointDown
    // address
    case addressResidential
    case addressMobile
    case addressHosting
    case proxyNone
    case proxyListed
    case torExit
    case warpOn
    case geoAgree(sources: Int, country: String)
    case geoDisagree(countries: [String])
    case timezoneMatch(String)
    case timezoneMismatch(system: String, address: String)
    // leaks
    case dnsMatch(country: String)
    case dnsMismatch(resolver: String, address: String)
    case ipv6None
    case ipv6Match(country: String)
    case ipv6Mismatch(ipv6: String, address: String)
    case udpSame
    case udpDifferent
    // route
    case routeDirect
    case routeSystemProxy
    case routeFakeIP
    case routeTunnel
    // reputation
    case blocklistsClean(total: Int)
    case blocklistsListed(listed: Int, total: Int)
    // status
    case statusOperational
    case statusDegraded(String)
    case statusMajor(String)
}

public struct CheckResult: Sendable, Equatable {
    public var id: CheckID
    public var status: CheckStatus
    public var kind: ResultKind

    public init(_ id: CheckID, _ status: CheckStatus, _ kind: ResultKind) {
        self.id = id
        self.status = status
        self.kind = kind
    }
}

public enum Verdict: Sendable, Equatable {
    case suitable
    case risky
    case unsuitable
    /// Not enough came back to say.
    case unknown
}

/// All the checks of one run and the verdict they add up to.
public struct NetReport: Sendable, Equatable {
    public var results: [CheckResult]
    public var verdict: Verdict

    public init(results: [CheckResult], verdict: Verdict) {
        self.results = results
        self.verdict = verdict
    }

    public func result(_ id: CheckID) -> CheckResult? { results.first { $0.id == id } }

    public func results(in category: CheckCategory) -> [CheckResult] { results.filter { $0.id.category == category } }

    /// What decides the verdict, worst first: failures, then warnings.
    public var attention: [CheckResult] {
        results.filter { $0.status == .failure || $0.status == .warning }.sorted { $0.status.rank > $1.status.rank }
    }

    /// The worst status among a category's checks, for the badge beside it.
    public func worst(in category: CheckCategory) -> CheckStatus {
        results(in: category).map(\.status).max { $0.rank < $1.rank } ?? .unavailable
    }

    public func count(_ status: CheckStatus) -> Int { results.filter { $0.status == status }.count }
}

// MARK: - The rules

/// Turns a snapshot into one result per check and a verdict. The rules are deliberately plain: a failure is something that stops Claude
/// working (an unsupported region, an API that refuses the region, a host that cannot be reached); a warning is something that makes an
/// account more likely to be questioned or the connection poorer (a hosting or proxy address, a listing, a leak, a time zone that does
/// not fit, slow or lossy answers). There is no score: every verdict comes with the checks that caused it.
public enum NetCheckEvaluator {
    /// A median above this is called slow.
    public static let slowMilliseconds = 1200
    /// A spread between the fastest and the slowest answer above this is called unsteady.
    public static let unsteadyMilliseconds = 1500

    public static func evaluate(_ snapshot: NetSnapshot) -> NetReport {
        let results = [
            region(snapshot), apiAccess(snapshot), egressConsistency(snapshot),
            endpoint(.app, .endpointApp, snapshot), endpoint(.api, .endpointAPI, snapshot), endpoint(.console, .endpointConsole, snapshot),
            addressType(snapshot), proxyFlags(snapshot), geoAgreement(snapshot), timezone(snapshot),
            dns(snapshot), ipv6(snapshot), udp(snapshot),
            route(snapshot),
            blocklists(snapshot),
            serviceStatus(snapshot),
        ]
        let verdict: Verdict
        if results.allSatisfy({ $0.status == .unavailable }) {
            verdict = .unknown
        } else if results.contains(where: { $0.status == .failure }) {
            verdict = .unsuitable
        } else if results.contains(where: { $0.status == .warning }) {
            verdict = .risky
        } else {
            verdict = .suitable
        }
        return NetReport(results: results, verdict: verdict)
    }

    // MARK: Access

    private static func region(_ s: NetSnapshot) -> CheckResult {
        guard let country = s.countryCode else { return CheckResult(.region, .unavailable, .unknown) }
        return SupportedRegions.supports(countryCode: country)
            ? CheckResult(.region, .pass, .regionSupported(country: country))
            : CheckResult(.region, .failure, .regionUnsupported(country: country))
    }

    private static func apiAccess(_ s: NetSnapshot) -> CheckResult {
        guard let probe = s.endpoint(.api), !probe.samples.isEmpty else { return CheckResult(.apiAccess, .unavailable, .unknown) }
        if !probe.isReachable { return CheckResult(.apiAccess, .failure, .apiUnreachable) }
        if probe.regionBlocked { return CheckResult(.apiAccess, .failure, .apiRefusedRegion) }
        if probe.challenged { return CheckResult(.apiAccess, .info, .apiChallenged) }
        return CheckResult(.apiAccess, .pass, .apiAccepted(status: probe.statusCode ?? 0))
    }

    private static func egressConsistency(_ s: NetSnapshot) -> CheckResult {
        guard let web = s.webEgress, let api = s.apiEgress else { return CheckResult(.egressConsistency, .unavailable, .unknown) }
        return web.ip == api.ip
            ? CheckResult(.egressConsistency, .pass, .egressSame)
            : CheckResult(.egressConsistency, .warning, .egressSplit(web: web.ip, api: api.ip))
    }

    // MARK: Connection

    private static func endpoint(_ role: EndpointRole, _ id: CheckID, _ s: NetSnapshot) -> CheckResult {
        guard let probe = s.endpoint(role), !probe.samples.isEmpty else { return CheckResult(id, .unavailable, .unknown) }
        if !probe.isReachable { return CheckResult(id, .failure, .endpointDown) }
        if probe.failedCount > 0 { return CheckResult(id, .warning, .endpointPartial(failed: probe.failedCount, total: probe.samples.count)) }
        let median = probe.medianMs ?? 0
        if median > slowMilliseconds { return CheckResult(id, .warning, .endpointSlow(medianMs: median)) }
        if let jitter = probe.jitterMs, jitter > unsteadyMilliseconds { return CheckResult(id, .warning, .endpointUnsteady(jitterMs: jitter)) }
        return probe.challenged
            ? CheckResult(id, .pass, .endpointChallenged(medianMs: median))
            : CheckResult(id, .pass, .endpointFast(medianMs: median))
    }

    // MARK: Address

    private static func addressType(_ s: NetSnapshot) -> CheckResult {
        guard let profile = s.profile, profile.isHosting != nil || profile.isMobile != nil else {
            return CheckResult(.addressType, .unavailable, .unknown)
        }
        if profile.isHosting == true { return CheckResult(.addressType, .warning, .addressHosting) }
        if profile.isMobile == true { return CheckResult(.addressType, .info, .addressMobile) }
        return CheckResult(.addressType, .pass, .addressResidential)
    }

    private static func proxyFlags(_ s: NetSnapshot) -> CheckResult {
        guard let profile = s.profile, profile.isProxy != nil || profile.isTorExit != nil else {
            return CheckResult(.proxyFlags, .unavailable, .unknown)
        }
        if profile.isTorExit == true { return CheckResult(.proxyFlags, .warning, .torExit) }
        if profile.isProxy == true { return CheckResult(.proxyFlags, .warning, .proxyListed) }
        if s.webEgress?.warp == true || s.apiEgress?.warp == true { return CheckResult(.proxyFlags, .info, .warpOn) }
        return CheckResult(.proxyFlags, .pass, .proxyNone)
    }

    private static func geoAgreement(_ s: NetSnapshot) -> CheckResult {
        var codes = s.geo.compactMap(\.countryCode)
        if let traced = s.webEgress?.countryCode { codes.append(traced) }
        guard codes.count >= 2 else { return CheckResult(.geoAgreement, .unavailable, .unknown) }
        let distinct = Set(codes)
        return distinct.count == 1
            ? CheckResult(.geoAgreement, .pass, .geoAgree(sources: codes.count, country: codes[0]))
            : CheckResult(.geoAgreement, .warning, .geoDisagree(countries: distinct.sorted()))
    }

    private static func timezone(_ s: NetSnapshot) -> CheckResult {
        guard let address = s.profile?.timezone, let system = TimeZone(identifier: s.systemTimeZone), let other = TimeZone(identifier: address)
        else { return CheckResult(.timezone, .unavailable, .unknown) }
        // Two names for the same clock (`Asia/Taipei`, `Asia/Shanghai`) are not told apart, which is the same blindness Claude has.
        return system.secondsFromGMT(for: s.date) == other.secondsFromGMT(for: s.date)
            ? CheckResult(.timezone, .pass, .timezoneMatch(address))
            : CheckResult(.timezone, .warning, .timezoneMismatch(system: s.systemTimeZone, address: address))
    }

    // MARK: Leaks

    private static func dns(_ s: NetSnapshot) -> CheckResult {
        guard let resolver = s.leaks.dnsResolverCountry else { return CheckResult(.dns, .unavailable, .unknown) }
        guard let country = s.countryCode else { return CheckResult(.dns, .info, .dnsMatch(country: resolver.uppercased())) }
        return resolver.uppercased() == country
            ? CheckResult(.dns, .pass, .dnsMatch(country: country))
            : CheckResult(.dns, .warning, .dnsMismatch(resolver: resolver.uppercased(), address: country))
    }

    private static func ipv6(_ s: NetSnapshot) -> CheckResult {
        guard s.ip != nil else { return CheckResult(.ipv6, .unavailable, .unknown) }
        guard s.leaks.ipv6Address != nil else { return CheckResult(.ipv6, .pass, .ipv6None) }
        guard let v6 = s.leaks.ipv6Country, let country = s.countryCode else { return CheckResult(.ipv6, .unavailable, .unknown) }
        return v6.uppercased() == country
            ? CheckResult(.ipv6, .pass, .ipv6Match(country: country))
            : CheckResult(.ipv6, .warning, .ipv6Mismatch(ipv6: v6.uppercased(), address: country))
    }

    private static func udp(_ s: NetSnapshot) -> CheckResult {
        guard let udp = s.leaks.udpAddress, let ip = s.ip, !udp.contains(":"), !ip.contains(":") else {
            return CheckResult(.udp, .unavailable, .unknown)
        }
        return udp == ip ? CheckResult(.udp, .pass, .udpSame) : CheckResult(.udp, .warning, .udpDifferent)
    }

    // MARK: Route

    private static func route(_ s: NetSnapshot) -> CheckResult {
        guard let route = s.route else { return CheckResult(.route, .unavailable, .unknown) }
        let fake = s.endpoints.contains { $0.remoteAddress.map(RouteInfo.isFakeIP) == true }
        if fake { return CheckResult(.route, .info, .routeFakeIP) }
        if route.hasProxy || s.endpoints.contains(where: \.anyViaProxy) { return CheckResult(.route, .info, .routeSystemProxy) }
        if route.hasTunnel || route.defaultRouteIsTunnel { return CheckResult(.route, .info, .routeTunnel) }
        return CheckResult(.route, .info, .routeDirect)
    }

    // MARK: Reputation and status

    private static func blocklists(_ s: NetSnapshot) -> CheckResult {
        let answered = s.blocklists.filter { $0.state != .unavailable }
        guard !answered.isEmpty else { return CheckResult(.blocklists, .unavailable, .unknown) }
        let listed = answered.filter { $0.state == .listed }.count
        return listed == 0
            ? CheckResult(.blocklists, .pass, .blocklistsClean(total: answered.count))
            : CheckResult(.blocklists, .warning, .blocklistsListed(listed: listed, total: answered.count))
    }

    private static func serviceStatus(_ s: NetSnapshot) -> CheckResult {
        guard let status = s.status else { return CheckResult(.serviceStatus, .unavailable, .unknown) }
        if status.isOperational { return CheckResult(.serviceStatus, .pass, .statusOperational) }
        return status.isSevere
            ? CheckResult(.serviceStatus, .warning, .statusMajor(status.description))
            : CheckResult(.serviceStatus, .info, .statusDegraded(status.description))
    }
}
