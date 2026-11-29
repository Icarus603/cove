import Foundation

// MARK: - What one run measures

/// What Cloudflare reported about one request of ours (`/cdn-cgi/trace`).
public struct EgressInfo: Sendable, Equatable {
    public var host: String
    public var ip: String
    public var countryCode: String?
    /// Cloudflare data-centre code, for example `TPE`.
    public var colo: String?
    /// Cloudflare WARP is on for this request.
    public var warp: Bool
    /// HTTP version Cloudflare saw (`http/2`, `http/3`).
    public var httpVersion: String?
    public var tlsVersion: String?

    public init(
        host: String = "", ip: String, countryCode: String? = nil, colo: String? = nil, warp: Bool = false,
        httpVersion: String? = nil, tlsVersion: String? = nil
    ) {
        self.host = host
        self.ip = ip
        self.countryCode = countryCode
        self.colo = colo
        self.warp = warp
        self.httpVersion = httpVersion
        self.tlsVersion = tlsVersion
    }
}

/// One lookup service's opinion of where an address is.
public struct GeoSample: Sendable, Equatable {
    public var source: String
    public var countryCode: String?
    public var country: String?
    public var region: String?
    public var city: String?
    public var latitude: Double?
    public var longitude: Double?

    public init(
        source: String, countryCode: String? = nil, country: String? = nil, region: String? = nil, city: String? = nil,
        latitude: Double? = nil, longitude: Double? = nil
    ) {
        self.source = source
        self.countryCode = countryCode
        self.country = country
        self.region = region
        self.city = city
        self.latitude = latitude
        self.longitude = longitude
    }

    /// "Taipei, New Taipei, Taiwan", whatever of it is known.
    public var placeName: String {
        [city, region, country].compactMap { $0 }.filter { !$0.isEmpty }.reduce(into: [String]()) { names, part in
            if names.last != part { names.append(part) }
        }.joined(separator: ", ")
    }
}

/// What is known about the exit address itself, merged from every lookup that answered.
public struct IPProfile: Sendable, Equatable {
    public var ip: String
    public var asn: String?
    public var organization: String?
    public var hostname: String?
    public var timezone: String?
    /// "Hosting provider / data centre" per the lookup. These flags are a third party's guess, not Anthropic's view.
    public var isHosting: Bool?
    public var isProxy: Bool?
    public var isMobile: Bool?
    public var isTorExit: Bool?

    public init(
        ip: String, asn: String? = nil, organization: String? = nil, hostname: String? = nil, timezone: String? = nil,
        isHosting: Bool? = nil, isProxy: Bool? = nil, isMobile: Bool? = nil, isTorExit: Bool? = nil
    ) {
        self.ip = ip
        self.asn = asn
        self.organization = organization
        self.hostname = hostname
        self.timezone = timezone
        self.isHosting = isHosting
        self.isProxy = isProxy
        self.isMobile = isMobile
        self.isTorExit = isTorExit
    }

    /// Fills the gaps of `self` with whatever `other` knows. Values already present win.
    public func merging(_ other: IPProfile) -> IPProfile {
        IPProfile(
            ip: ip,
            asn: asn ?? other.asn,
            organization: organization ?? other.organization,
            hostname: hostname ?? other.hostname,
            timezone: timezone ?? other.timezone,
            isHosting: isHosting ?? other.isHosting,
            isProxy: isProxy ?? other.isProxy,
            isMobile: isMobile ?? other.isMobile,
            isTorExit: isTorExit ?? other.isTorExit)
    }
}

// MARK: Endpoints

/// The Claude hosts the checks talk to, and what each is for.
public enum EndpointRole: String, Sendable, CaseIterable, Hashable {
    /// claude.ai, the chat app.
    case app
    /// api.anthropic.com, which the API, the SDKs and Claude Code use. Its answer to a request without a key says outright
    /// whether the region is refused.
    case api
    /// platform.claude.com, the Console and the developer docs.
    case console

    public var host: String {
        switch self {
        case .app: return "claude.ai"
        case .api: return "api.anthropic.com"
        case .console: return "platform.claude.com"
        }
    }

    public var path: String {
        switch self {
        case .api: return "/v1/models"
        case .app, .console: return "/"
        }
    }

    /// How many times the checks ask. The API gets the most: it carries the traffic that matters most (Claude Code, the SDKs).
    public var sampleCount: Int {
        switch self {
        case .api: return 5
        case .app, .console: return 3
        }
    }
}

/// Where the time of one request went, from `URLSessionTaskMetrics`. Every part is optional: a reused connection has no lookup or
/// handshake of its own.
public struct TransferMetrics: Sendable, Equatable {
    public var dnsMs: Int?
    /// The TCP handshake, without the TLS one.
    public var connectMs: Int?
    public var tlsMs: Int?
    /// From the request being sent to the first byte of the answer: the server and the path to it.
    public var waitMs: Int?
    public var totalMs: Int
    /// `h2`, `h3`, `http/1.1`.
    public var networkProtocol: String?
    /// The address the connection really went to. A fake-IP proxy shows up here as `198.18.x.x`.
    public var remoteAddress: String?
    public var reusedConnection: Bool
    /// CFNetwork says the connection went through a proxy it was configured with.
    public var viaProxy: Bool

    public init(
        dnsMs: Int? = nil, connectMs: Int? = nil, tlsMs: Int? = nil, waitMs: Int? = nil, totalMs: Int,
        networkProtocol: String? = nil, remoteAddress: String? = nil, reusedConnection: Bool = false, viaProxy: Bool = false
    ) {
        self.dnsMs = dnsMs
        self.connectMs = connectMs
        self.tlsMs = tlsMs
        self.waitMs = waitMs
        self.totalMs = totalMs
        self.networkProtocol = networkProtocol
        self.remoteAddress = remoteAddress
        self.reusedConnection = reusedConnection
        self.viaProxy = viaProxy
    }
}

/// One request to a Claude host.
public struct ProbeSample: Sendable, Equatable {
    /// Any HTTP answer at all means the host answered.
    public var answered: Bool
    public var statusCode: Int?
    /// Cloudflare answered with its "Just a moment" check. Plain clients get this on the web hosts all the time, so it says nothing
    /// bad about the address.
    public var challenged: Bool
    /// The API refused the region outright.
    public var regionBlocked: Bool
    public var metrics: TransferMetrics?
    /// `URLError` code of a failed request.
    public var errorCode: Int?

    public init(
        answered: Bool, statusCode: Int? = nil, challenged: Bool = false, regionBlocked: Bool = false,
        metrics: TransferMetrics? = nil, errorCode: Int? = nil
    ) {
        self.answered = answered
        self.statusCode = statusCode
        self.challenged = challenged
        self.regionBlocked = regionBlocked
        self.metrics = metrics
        self.errorCode = errorCode
    }

    public var totalMs: Int? { metrics?.totalMs }
}

/// All the requests to one host and what they add up to.
public struct EndpointProbe: Sendable, Equatable {
    public var role: EndpointRole
    public var samples: [ProbeSample]

    public init(role: EndpointRole, samples: [ProbeSample]) {
        self.role = role
        self.samples = samples
    }

    public var host: String { role.host }
    public var answeredCount: Int { samples.filter(\.answered).count }
    public var failedCount: Int { samples.count - answeredCount }
    public var isReachable: Bool { answeredCount > 0 }
    public var regionBlocked: Bool { samples.contains(where: \.regionBlocked) }
    public var challenged: Bool { samples.contains(where: \.challenged) }
    public var statusCode: Int? { samples.last(where: \.answered)?.statusCode }

    /// Total times of the requests that were answered, sorted.
    public var times: [Int] { samples.filter(\.answered).compactMap(\.totalMs).sorted() }
    public var minMs: Int? { times.first }
    public var maxMs: Int? { times.last }
    public var medianMs: Int? { times.isEmpty ? nil : times[times.count / 2] }
    /// Spread between the slowest and the fastest answer.
    public var jitterMs: Int? {
        guard let min = minMs, let max = maxMs, times.count > 1 else { return nil }
        return max - min
    }

    /// The median of one phase over the requests that have it.
    public func medianPhase(_ phase: KeyPath<TransferMetrics, Int?>) -> Int? {
        let values = samples.filter(\.answered).compactMap { $0.metrics?[keyPath: phase] }.sorted()
        return values.isEmpty ? nil : values[values.count / 2]
    }

    public var networkProtocol: String? { samples.last(where: \.answered)?.metrics?.networkProtocol }
    public var remoteAddress: String? { samples.last(where: \.answered)?.metrics?.remoteAddress }
    public var anyViaProxy: Bool { samples.contains { $0.metrics?.viaProxy == true } }
}

// MARK: Status page

public struct StatusComponent: Sendable, Equatable {
    public var name: String
    /// `operational`, `degraded_performance`, `partial_outage`, `major_outage`, `under_maintenance`.
    public var status: String

    public init(name: String, status: String) {
        self.name = name
        self.status = status
    }

    public var isOperational: Bool { status == "operational" }
}

public struct StatusIncident: Sendable, Equatable {
    public var name: String
    /// `investigating`, `identified`, `monitoring`, `resolved`.
    public var status: String
    /// `none`, `minor`, `major`, `critical`.
    public var impact: String

    public init(name: String, status: String, impact: String) {
        self.name = name
        self.status = status
        self.impact = impact
    }
}

/// status.claude.com (Statuspage's `summary.json`).
public struct StatusSummary: Sendable, Equatable {
    /// `none`, `minor`, `major`, `critical`.
    public var indicator: String
    public var description: String
    public var components: [StatusComponent]
    public var incidents: [StatusIncident]

    public init(indicator: String, description: String, components: [StatusComponent] = [], incidents: [StatusIncident] = []) {
        self.indicator = indicator
        self.description = description
        self.components = components
        self.incidents = incidents
    }

    public var isOperational: Bool { indicator == "none" }
    public var isSevere: Bool { indicator == "major" || indicator == "critical" }
}

// MARK: Reputation and leaks

public enum BlocklistState: Sendable, Equatable {
    case clean
    case listed
    /// The list did not answer, or refuses public resolvers, so it says nothing either way.
    case unavailable
}

public struct BlocklistResult: Sendable, Equatable {
    public var zone: String
    public var state: BlocklistState

    public init(zone: String, state: BlocklistState) {
        self.zone = zone
        self.state = state
    }
}

/// The three leak checks.
public struct LeakReport: Sendable, Equatable {
    /// The resolver the system really uses, as the public internet sees it.
    public var dnsResolverIP: String?
    public var dnsResolverCountry: String?
    public var dnsResolverOrg: String?
    /// The device has a working IPv6 route. `nil` means it has none, which is fine.
    public var ipv6Address: String?
    public var ipv6Country: String?
    /// The address a STUN server sees over UDP.
    public var udpAddress: String?

    public init(
        dnsResolverIP: String? = nil, dnsResolverCountry: String? = nil, dnsResolverOrg: String? = nil,
        ipv6Address: String? = nil, ipv6Country: String? = nil, udpAddress: String? = nil
    ) {
        self.dnsResolverIP = dnsResolverIP
        self.dnsResolverCountry = dnsResolverCountry
        self.dnsResolverOrg = dnsResolverOrg
        self.ipv6Address = ipv6Address
        self.ipv6Country = ipv6Country
        self.udpAddress = udpAddress
    }
}

/// Everything one run found out. Every part is optional: a lookup that failed leaves its part empty and the rest still counts.
public struct NetSnapshot: Sendable, Equatable {
    public var date: Date
    /// The address the world sees, from whichever trace answered first.
    public var ip: String?
    /// What Cloudflare saw on `claude.ai` and on `api.anthropic.com`. Split routing can make the two differ.
    public var webEgress: EgressInfo?
    public var apiEgress: EgressInfo?
    public var profile: IPProfile?
    public var geo: [GeoSample]
    public var endpoints: [EndpointProbe]
    public var status: StatusSummary?
    public var blocklists: [BlocklistResult]
    public var leaks: LeakReport
    public var route: RouteInfo?
    /// The Mac's own time zone identifier, to compare with the one the address implies.
    public var systemTimeZone: String

    public init(
        date: Date = Date(), ip: String? = nil, webEgress: EgressInfo? = nil, apiEgress: EgressInfo? = nil, profile: IPProfile? = nil,
        geo: [GeoSample] = [], endpoints: [EndpointProbe] = [], status: StatusSummary? = nil, blocklists: [BlocklistResult] = [],
        leaks: LeakReport = LeakReport(), route: RouteInfo? = nil, systemTimeZone: String = TimeZone.current.identifier
    ) {
        self.date = date
        self.ip = ip
        self.webEgress = webEgress
        self.apiEgress = apiEgress
        self.profile = profile
        self.geo = geo
        self.endpoints = endpoints
        self.status = status
        self.blocklists = blocklists
        self.leaks = leaks
        self.route = route
        self.systemTimeZone = systemTimeZone
    }

    public func endpoint(_ role: EndpointRole) -> EndpointProbe? { endpoints.first { $0.role == role } }

    /// The country Claude is judged by: what Cloudflare saw for claude.ai, else for the API, else what the lookups say.
    public var countryCode: String? {
        if let code = webEgress?.countryCode, !code.isEmpty { return code.uppercased() }
        if let code = apiEgress?.countryCode, !code.isEmpty { return code.uppercased() }
        return geo.compactMap(\.countryCode).first?.uppercased()
    }
}
