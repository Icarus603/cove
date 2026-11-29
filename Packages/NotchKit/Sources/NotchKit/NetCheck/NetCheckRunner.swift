import Foundation
import Network
import dnssd

/// One answer of a fetch, with the timing of the request when the system reported it.
public struct FetchResult: Sendable {
    public var data: Data
    public var response: HTTPURLResponse
    public var metrics: TransferMetrics?

    public init(data: Data, response: HTTPURLResponse, metrics: TransferMetrics? = nil) {
        self.data = data
        self.response = response
        self.metrics = metrics
    }
}

/// How the checks fetch a URL. The real one is a `URLSession`; the tests hand in canned answers.
public protocol NetCheckFetching: Sendable {
    func fetch(_ request: URLRequest) async throws -> FetchResult
}

/// Collects what `URLSession` measured for one request.
private final class MetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var collected: TransferMetrics?

    var metrics: TransferMetrics? {
        lock.lock()
        defer { lock.unlock() }
        return collected
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let transaction = metrics.transactionMetrics.last else { return }
        func ms(_ start: Date?, _ end: Date?) -> Int? {
            guard let start, let end else { return nil }
            return max(Int((end.timeIntervalSince(start) * 1000).rounded()), 0)
        }
        let tls = ms(transaction.secureConnectionStartDate, transaction.secureConnectionEndDate)
        var connect = ms(transaction.connectStartDate, transaction.connectEndDate)
        if let all = connect, let tls { connect = max(all - tls, 0) }
        let converted = TransferMetrics(
            dnsMs: ms(transaction.domainLookupStartDate, transaction.domainLookupEndDate),
            connectMs: connect,
            tlsMs: tls,
            waitMs: ms(transaction.requestStartDate, transaction.responseStartDate),
            totalMs: Int((metrics.taskInterval.duration * 1000).rounded()),
            networkProtocol: transaction.networkProtocolName,
            remoteAddress: transaction.remoteAddress,
            reusedConnection: transaction.isReusedConnection,
            viaProxy: transaction.isProxyConnection)
        lock.lock()
        collected = converted
        lock.unlock()
    }
}

/// Every request gets a session of its own, so each one pays for its own lookup and handshake and the numbers show the path rather
/// than a warm connection. The session is ephemeral: nothing is cached and no cookies are kept.
public struct URLSessionFetcher: NetCheckFetching {
    public init() {}

    public func fetch(_ request: URLRequest) async throws -> FetchResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let collector = MetricsCollector()
        let (data, response) = try await session.data(for: request, delegate: collector)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return FetchResult(data: data, response: http, metrics: collector.metrics)
    }
}

/// Runs every check once and gathers the results into a `NetSnapshot`. Each check is independent: one that times out or fails
/// leaves its part of the snapshot empty and the others carry on.
public struct NetCheckRunner: Sendable {
    public var fetcher: any NetCheckFetching
    /// Looks up a TXT record through the system resolver (the one the Mac really uses). Replaceable for tests.
    public var txtLookup: @Sendable (String) async -> [String]
    /// Asks a STUN server for the address it sees over UDP. Replaceable for tests.
    public var stunLookup: @Sendable () async -> String?
    /// How the Mac is set up to route traffic. Replaceable for tests.
    public var routeReader: @Sendable () -> RouteInfo
    public var timeout: TimeInterval
    /// Pause between two requests to the same host.
    public var sampleGap: TimeInterval

    public init(
        fetcher: any NetCheckFetching = URLSessionFetcher(),
        txtLookup: @escaping @Sendable (String) async -> [String] = { await SystemDNS.txt($0, timeout: 4) },
        stunLookup: @escaping @Sendable () async -> String? = { await StunClient.mappedAddress(host: "stun.cloudflare.com", port: 3478, timeout: 4) },
        routeReader: @escaping @Sendable () -> RouteInfo = { SystemRoute.read() },
        timeout: TimeInterval = 10,
        sampleGap: TimeInterval = 0.4
    ) {
        self.fetcher = fetcher
        self.txtLookup = txtLookup
        self.stunLookup = stunLookup
        self.routeReader = routeReader
        self.timeout = timeout
        self.sampleGap = sampleGap
    }

    private static let userAgent = "Cove"

    // MARK: Requests

    private func request(_ url: String, accept: String? = nil) -> URLRequest? {
        guard let url = URL(string: url) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        return request
    }

    private func body(_ url: String, accept: String? = nil) async -> Data? {
        guard let request = request(url, accept: accept), let result = try? await fetcher.fetch(request),
              (200..<300).contains(result.response.statusCode) else { return nil }
        return result.data
    }

    private func trace(host: String) async -> EgressInfo? {
        guard let data = await body("https://\(host)/cdn-cgi/trace") else { return nil }
        return NetCheckParsers.trace(String(decoding: data, as: UTF8.self), host: host)
    }

    private func sample(_ role: EndpointRole) async -> ProbeSample {
        guard let request = request("https://\(role.host)\(role.path)") else { return ProbeSample(answered: false) }
        do {
            let result = try await fetcher.fetch(request)
            var headers: [String: String] = [:]
            for (key, value) in result.response.allHeaderFields {
                if let key = key as? String, let value = value as? String { headers[key] = value }
            }
            return NetCheckParsers.sample(
                role: role, status: result.response.statusCode, headers: headers, body: result.data, metrics: result.metrics)
        } catch {
            return ProbeSample(answered: false, errorCode: (error as NSError).code)
        }
    }

    private func probe(_ role: EndpointRole) async -> EndpointProbe {
        var samples: [ProbeSample] = []
        for index in 0..<role.sampleCount {
            if index > 0, sampleGap > 0 { try? await Task.sleep(nanoseconds: UInt64(sampleGap * 1_000_000_000)) }
            samples.append(await sample(role))
        }
        return EndpointProbe(role: role, samples: samples)
    }

    /// One list's answer, asked of each DoH service in turn until one gives a usable reply.
    private func blocklist(ip: String, zone: String) async -> BlocklistResult {
        guard let name = NetCheckParsers.blocklistName(ip: ip, zone: zone) else { return BlocklistResult(zone: zone, state: .unavailable) }
        for endpoint in NetCheckParsers.dohEndpoints {
            guard let data = await body("\(endpoint)?name=\(name)&type=A", accept: "application/dns-json") else { continue }
            let state = NetCheckParsers.blocklistState(data)
            if state != .unavailable { return BlocklistResult(zone: zone, state: state) }
        }
        return BlocklistResult(zone: zone, state: .unavailable)
    }

    /// Geolocates any address (the resolver, the IPv6 address) with ipwho.is.
    private func locate(_ ip: String) async -> (GeoSample, IPProfile)? {
        guard let data = await body("https://ipwho.is/\(ip)") else { return nil }
        return NetCheckParsers.ipWhoIs(data)
    }

    // MARK: Run

    public func run(now: Date = Date()) async -> NetSnapshot {
        // Round one needs nothing but the network: the traces, the probes, the status page and the three leak checks.
        async let webTrace = trace(host: EndpointRole.app.host)
        async let apiTrace = trace(host: EndpointRole.api.host)
        async let endpoints = withTaskGroup(of: EndpointProbe.self) { group -> [EndpointProbe] in
            for role in EndpointRole.allCases { group.addTask { await probe(role) } }
            let all = await group.reduce(into: []) { $0.append($1) }
            return EndpointRole.allCases.compactMap { role in all.first { $0.role == role } }
        }
        async let statusData = body("https://status.claude.com/api/v2/summary.json")
        async let v6 = body("https://api6.ipify.org")
        async let udp = stunLookup()
        async let resolverTXT = txtLookup("o-o.myaddr.l.google.com")

        var snapshot = NetSnapshot(date: now)
        snapshot.route = routeReader()
        snapshot.webEgress = await webTrace
        snapshot.apiEgress = await apiTrace
        snapshot.endpoints = await endpoints
        snapshot.status = await statusData.flatMap(NetCheckParsers.statusSummary)
        snapshot.leaks.udpAddress = await udp
        let resolver = NetCheckParsers.resolverAddress(fromTXT: await resolverTXT)
        let ipv6 = (await v6).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }

        snapshot.ip = snapshot.webEgress?.ip ?? snapshot.apiEgress?.ip
        if snapshot.ip == nil, let data = await body("https://api.ipify.org") {
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if NetCheckParsers.isIPAddress(text) { snapshot.ip = text }
        }

        // Round two needs the address.
        guard let ip = snapshot.ip else { return snapshot }
        async let ipAPICom = body("http://ip-api.com/json/\(ip)?fields=status,country,countryCode,regionName,city,lat,lon,isp,as,mobile,proxy,hosting,query")
        async let ipAPIIs = body("https://api.ipapi.is/?q=\(ip)")
        async let ipWho = body("https://ipwho.is/\(ip)")
        async let tor = body("https://onionoo.torproject.org/details?search=\(ip)&fields=flags")
        async let lists = withTaskGroup(of: BlocklistResult.self) { group -> [BlocklistResult] in
            for zone in NetCheckParsers.blocklistZones { group.addTask { await blocklist(ip: ip, zone: zone) } }
            let all = await group.reduce(into: []) { $0.append($1) }
            return NetCheckParsers.blocklistZones.compactMap { zone in all.first { $0.zone == zone } }
        }
        async let resolverGeo: (GeoSample, IPProfile)? = {
            guard let resolver else { return nil }
            return await locate(resolver)
        }()
        async let v6Geo: (GeoSample, IPProfile)? = {
            guard let ipv6, NetCheckParsers.isIPAddress(ipv6), ipv6.contains(":") else { return nil }
            return await locate(ipv6)
        }()

        var profile = IPProfile(ip: ip)
        for (data, parse) in [
            (await ipAPICom, NetCheckParsers.ipAPICom), (await ipWho, NetCheckParsers.ipWhoIs), (await ipAPIIs, NetCheckParsers.ipAPIIs),
        ] {
            guard let data, let (geo, found) = parse(data) else { continue }
            snapshot.geo.append(geo)
            profile = profile.merging(found)
        }
        if let data = await tor, let isExit = NetCheckParsers.torExit(data) { profile.isTorExit = isExit }
        snapshot.profile = profile
        snapshot.blocklists = await lists

        snapshot.leaks.dnsResolverIP = resolver
        if let (geo, found) = await resolverGeo {
            snapshot.leaks.dnsResolverCountry = geo.countryCode
            snapshot.leaks.dnsResolverOrg = found.organization
        }
        if let ipv6, NetCheckParsers.isIPAddress(ipv6), ipv6.contains(":") {
            snapshot.leaks.ipv6Address = ipv6
            if let (geo, _) = await v6Geo { snapshot.leaks.ipv6Country = geo.countryCode }
        }
        return snapshot
    }
}

// MARK: - System DNS

/// TXT lookups through the system resolver (mDNSResponder), so the answer is the resolver the Mac really uses, whatever a proxy or a
/// VPN has put in front of it. `dig` and plain A lookups cannot show this: a fake-IP proxy rewrites A answers, but TXT passes through.
public enum SystemDNS {
    private final class Box: @unchecked Sendable {
        var strings: [String] = []
        var finished = false
    }

    public static func txt(_ name: String, timeout: TimeInterval) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: txtBlocking(name, timeout: timeout))
            }
        }
    }

    private static func txtBlocking(_ name: String, timeout: TimeInterval) -> [String] {
        let box = Box()
        let context = Unmanaged.passRetained(box).toOpaque()
        var ref: DNSServiceRef?
        let callback: DNSServiceQueryRecordReply = { _, flags, _, error, _, _, _, length, data, _, context in
            guard let context else { return }
            let box = Unmanaged<Box>.fromOpaque(context).takeUnretainedValue()
            if error == kDNSServiceErr_NoError, flags & kDNSServiceFlagsAdd != 0, let data {
                let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: Int(length))
                var index = 0
                while index < bytes.count {
                    let size = Int(bytes[index])
                    let end = min(index + 1 + size, bytes.count)
                    box.strings.append(String(decoding: bytes[(index + 1)..<end], as: UTF8.self))
                    index = end
                }
            }
            box.finished = true
        }
        let status = DNSServiceQueryRecord(
            &ref, 0, 0, name, UInt16(kDNSServiceType_TXT), UInt16(kDNSServiceClass_IN), callback, context)
        defer { Unmanaged<Box>.fromOpaque(context).release() }
        guard status == kDNSServiceErr_NoError, let ref else { return [] }
        defer { DNSServiceRefDeallocate(ref) }

        let fd = DNSServiceRefSockFD(ref)
        let deadline = Date().addingTimeInterval(timeout)
        while !box.finished, Date() < deadline {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&descriptor, 1, 100) > 0 { DNSServiceProcessResult(ref) }
        }
        return box.strings
    }
}

// MARK: - STUN

/// One STUN Binding request over UDP: the address the server sees is the one the rest of the internet sees for UDP traffic, which a
/// proxy that only takes over TCP would not hide.
public enum StunClient {
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func run(_ body: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            body()
        }
    }

    public static func mappedAddress(host: String, port: UInt16, timeout: TimeInterval) async -> String? {
        let transaction = (0..<12).map { _ in UInt8.random(in: 0...255) }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .udp)
        return await withCheckedContinuation { continuation in
            let once = Once()
            let finish: @Sendable (String?) -> Void = { address in
                once.run {
                    connection.cancel()
                    continuation.resume(returning: address)
                }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: NetCheckParsers.stunRequest(transactionID: transaction), completion: .contentProcessed { error in
                        if error != nil { finish(nil) }
                    })
                    connection.receiveMessage { data, _, _, error in
                        if let data, error == nil {
                            finish(NetCheckParsers.stunMappedAddress(data, transactionID: transaction))
                        } else {
                            finish(nil)
                        }
                    }
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}
