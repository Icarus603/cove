import Foundation
import Testing
@testable import NotchKit

private func data(_ text: String) -> Data { Data(text.utf8) }

@Suite struct NetCheckParserTests {
    @Test func traceReadsTheFieldsThatMatter() {
        let text = "fl=80f541\nh=claude.ai\nip=180.176.224.30\ncolo=TPE\nhttp=http/2\ntls=TLSv1.3\nloc=tw\nwarp=off\n"
        let info = NetCheckParsers.trace(text, host: "claude.ai")
        #expect(info == EgressInfo(host: "claude.ai", ip: "180.176.224.30", countryCode: "TW", colo: "TPE", warp: false, httpVersion: "http/2", tlsVersion: "TLSv1.3"))
        #expect(NetCheckParsers.trace("warp=on\nip=2001:db8::1\n")?.warp == true)
        #expect(NetCheckParsers.trace("h=claude.ai\n") == nil)
        #expect(NetCheckParsers.trace("") == nil)
    }

    @Test func ipAPIComCarriesTheFlags() throws {
        let body = data(#"{"status":"success","country":"Taiwan","countryCode":"TW","regionName":"New Taipei","city":"Xindian District","lat":24.95,"lon":121.53,"isp":"Kbro CO. Ltd.","as":"AS38841 kbro CO. Ltd.","mobile":false,"proxy":true,"hosting":false,"query":"180.176.224.30"}"#)
        let (geo, profile) = try #require(NetCheckParsers.ipAPICom(body))
        #expect(geo.countryCode == "TW")
        #expect(geo.city == "Xindian District")
        #expect(geo.placeName == "Xindian District, New Taipei, Taiwan")
        #expect(profile.asn == "AS38841")
        #expect(profile.isProxy == true)
        #expect(profile.isHosting == false)
        #expect(NetCheckParsers.ipAPICom(data(#"{"status":"fail","message":"reserved range"}"#)) == nil)
    }

    @Test func ipAPIIsNamesTheCountryButNotItsCode() throws {
        let body = data(#"{"ip":"180.176.224.30","hostname":"180-176-224-30.dynamic.kbronet.com.tw","company":"kbro CO. Ltd.","asn":"AS38841 kbro CO. Ltd.","city":"Xindian District","region":"New Taipei City","country":"Taiwan","lat":24.9547,"lon":121.5354,"timezone":"Asia/Taipei"}"#)
        let (geo, profile) = try #require(NetCheckParsers.ipAPIIs(body))
        #expect(geo.countryCode == nil)
        #expect(geo.country == "Taiwan")
        #expect(profile.hostname == "180-176-224-30.dynamic.kbronet.com.tw")
        #expect(profile.timezone == "Asia/Taipei")
        #expect(NetCheckParsers.ipAPIIs(data(#"{"error":"rate limit"}"#)) == nil)
    }

    @Test func ipWhoIsReadsCodeAndTimezone() throws {
        let body = data(#"{"ip":"1.2.3.4","success":true,"country":"Taiwan","country_code":"TW","region":"New Taipei","city":"Taipei","latitude":25.05,"longitude":121.52,"connection":{"asn":38841,"org":"kbro","isp":"kbro"},"timezone":{"id":"Asia/Taipei"}}"#)
        let (geo, profile) = try #require(NetCheckParsers.ipWhoIs(body))
        #expect(geo.countryCode == "TW")
        #expect(profile.asn == "AS38841")
        #expect(profile.timezone == "Asia/Taipei")
        #expect(NetCheckParsers.ipWhoIs(data(#"{"success":false,"message":"Invalid IP address"}"#)) == nil)
    }

    @Test func torExitNeedsAnExitFlag() {
        #expect(NetCheckParsers.torExit(data(#"{"relays":[],"bridges":[]}"#)) == false)
        #expect(NetCheckParsers.torExit(data(#"{"relays":[{"flags":["Fast","Running"]}]}"#)) == false)
        #expect(NetCheckParsers.torExit(data(#"{"relays":[{"flags":["Exit","Fast"]}]}"#)) == true)
        #expect(NetCheckParsers.torExit(data("oops")) == nil)
    }

    @Test func blocklistNamesReverseTheAddress() {
        #expect(NetCheckParsers.blocklistName(ip: "180.176.224.30", zone: "bl.spamcop.net") == "30.224.176.180.bl.spamcop.net")
        #expect(NetCheckParsers.blocklistName(ip: "2001:db8::1", zone: "bl.spamcop.net") == nil)
        #expect(NetCheckParsers.blocklistName(ip: "1.2.3.999", zone: "x.y") == nil)
    }

    @Test func blocklistAnswers() {
        #expect(NetCheckParsers.blocklistState(data(#"{"Status":3}"#)) == .clean)
        #expect(NetCheckParsers.blocklistState(data(#"{"Status":0}"#)) == .clean)
        #expect(NetCheckParsers.blocklistState(data(#"{"Status":0,"Answer":[{"data":"127.0.0.2"}]}"#)) == .listed)
        #expect(NetCheckParsers.blocklistState(data(#"{"Status":0,"Answer":[{"data":"127.255.255.254"}]}"#)) == .unavailable)
        #expect(NetCheckParsers.blocklistState(data(#"{"Status":2}"#)) == .unavailable)
        #expect(NetCheckParsers.blocklistState(data("not json")) == .unavailable)
    }

    @Test func statusSummaryKeepsStandaloneComponentsAndOpenIncidents() throws {
        let body = data(#"""
        {"status":{"indicator":"minor","description":"Partially Degraded Service"},
         "components":[
          {"name":"claude.ai","status":"degraded_performance","group_id":null,"group":false},
          {"name":"Claude Platform on AWS","status":"operational","group_id":"abc"},
          {"name":"Claude API (api.anthropic.com)","status":"operational","group_id":null},
          {"name":"Claude on Cloud Platforms","status":"operational","group":true}],
         "incidents":[
          {"name":"Add-in missing","status":"monitoring","impact":"major"},
          {"name":"Old one","status":"resolved","impact":"minor"}]}
        """#)
        let summary = try #require(NetCheckParsers.statusSummary(body))
        #expect(summary.indicator == "minor")
        #expect(summary.components.map(\.name) == ["claude.ai", "Claude API (api.anthropic.com)"])
        #expect(summary.components.first?.isOperational == false)
        #expect(summary.incidents == [StatusIncident(name: "Add-in missing", status: "monitoring", impact: "major")])
        #expect(!summary.isOperational)
        #expect(!summary.isSevere)
        #expect(NetCheckParsers.statusSummary(data(#"{"status":{"indicator":"critical"}}"#))?.isSevere == true)
        #expect(NetCheckParsers.statusSummary(data("{}")) == nil)
    }

    @Test func aCheckPageIsNotABlock() {
        let web = NetCheckParsers.sample(role: .app, status: 403, headers: ["CF-Mitigated": "challenge"], body: data("<title>Just a moment...</title>"), metrics: nil)
        #expect(web.answered)
        #expect(web.challenged)
        #expect(!web.regionBlocked)
        let api = NetCheckParsers.sample(role: .api, status: 403, headers: ["cf-mitigated": "challenge"], body: data(""), metrics: nil)
        #expect(!api.regionBlocked)
    }

    @Test func theAPISaysWhenTheRegionIsRefused() {
        #expect(NetCheckParsers.sample(role: .api, status: 403, headers: [:], body: data("Request not allowed"), metrics: nil).regionBlocked)
        // The normal answers to a request without a key are not a refusal.
        #expect(!NetCheckParsers.sample(role: .api, status: 401, headers: [:], body: data("{}"), metrics: nil).regionBlocked)
        #expect(!NetCheckParsers.sample(role: .api, status: 404, headers: [:], body: data("{}"), metrics: nil).regionBlocked)
        // Only the API host can refuse a region this way.
        #expect(!NetCheckParsers.sample(role: .app, status: 403, headers: [:], body: data("denied"), metrics: nil).regionBlocked)
    }

    @Test func stunRoundTripV4() {
        let transaction: [UInt8] = Array(1...12)
        let request = NetCheckParsers.stunRequest(transactionID: transaction)
        #expect(request.count == 20)
        #expect([UInt8](request.prefix(2)) == [0x00, 0x01])
        let cookie: [UInt8] = [0x21, 0x12, 0xA4, 0x42]
        let address = zip([180, 176, 224, 30] as [UInt8], cookie).map { $0 ^ $1 }
        var response: [UInt8] = [0x01, 0x01, 0x00, 0x0C, 0x21, 0x12, 0xA4, 0x42] + transaction
        response += [0x00, 0x20, 0x00, 0x08, 0x00, 0x01, 0xFF ^ 0x21, 0x65 ^ 0x12] + address
        #expect(NetCheckParsers.stunMappedAddress(Data(response), transactionID: transaction) == "180.176.224.30")
        #expect(NetCheckParsers.stunMappedAddress(Data(response), transactionID: Array(repeating: 9, count: 12)) == nil)
        #expect(NetCheckParsers.stunMappedAddress(Data([1, 2, 3]), transactionID: transaction) == nil)
    }

    @Test func stunRoundTripV6() {
        let transaction: [UInt8] = Array(10...21)
        let plain: [UInt8] = [0x24, 0x00, 0xCB, 0x00, 0x14, 0x84, 0x10, 0x24, 0, 0, 0, 0, 0x68, 0x17, 0x61, 0x98]
        let xored = zip(plain, [0x21, 0x12, 0xA4, 0x42] + transaction).map { $0 ^ $1 }
        var response: [UInt8] = [0x01, 0x01, 0x00, 0x18, 0x21, 0x12, 0xA4, 0x42] + transaction
        response += [0x00, 0x20, 0x00, 0x14, 0x00, 0x02, 0x00, 0x00] + xored
        #expect(NetCheckParsers.stunMappedAddress(Data(response), transactionID: transaction) == "2400:cb00:1484:1024::6817:6198")
    }

    @Test func resolverAddressSkipsOtherStrings() {
        #expect(NetCheckParsers.resolverAddress(fromTXT: ["edns0-client-subnet 1.2.3.0/24", "2400:cb00:1484:1024::6817:6198"]) == "2400:cb00:1484:1024::6817:6198")
        #expect(NetCheckParsers.resolverAddress(fromTXT: ["74.125.41.22"]) == "74.125.41.22")
        #expect(NetCheckParsers.resolverAddress(fromTXT: ["nope"]) == nil)
        #expect(NetCheckParsers.resolverAddress(fromTXT: []) == nil)
    }
}

@Suite struct SupportedRegionsTests {
    @Test func theListMatchesAnthropicsPage() {
        for code in ["TW", "jp", "US", "GB", "SG", "KR"] { #expect(SupportedRegions.supports(countryCode: code)) }
        for code in ["CN", "RU", "HK", "KP", "IR"] { #expect(!SupportedRegions.supports(countryCode: code)) }
        #expect(SupportedRegions.claude.count > 150)
        #expect(SupportedRegions.claude.allSatisfy { $0.count == 2 })
        #expect(SupportedRegions.copiedOn == "2026-11-29")
    }
}

@Suite struct EndpointProbeTests {
    private func sample(_ ms: Int?, status: Int = 401, dns: Int? = nil, proxy: Bool = false, address: String? = nil) -> ProbeSample {
        guard let ms else { return ProbeSample(answered: false, errorCode: -1001) }
        return ProbeSample(
            answered: true, statusCode: status,
            metrics: TransferMetrics(dnsMs: dns, connectMs: 10, tlsMs: 20, waitMs: ms - 30, totalMs: ms, networkProtocol: "h2", remoteAddress: address, viaProxy: proxy))
    }

    @Test func statisticsLeaveOutFailures() {
        let probe = EndpointProbe(role: .api, samples: [sample(300), sample(nil), sample(100), sample(200), sample(900)])
        #expect(probe.answeredCount == 4)
        #expect(probe.failedCount == 1)
        #expect(probe.isReachable)
        #expect(probe.times == [100, 200, 300, 900])
        #expect(probe.minMs == 100)
        #expect(probe.maxMs == 900)
        #expect(probe.medianMs == 300)
        #expect(probe.jitterMs == 800)
        #expect(probe.networkProtocol == "h2")
        #expect(probe.medianPhase(\.connectMs) == 10)
        #expect(probe.medianPhase(\.dnsMs) == nil)
    }

    @Test func nothingAnsweredMeansNothingToReport() {
        let probe = EndpointProbe(role: .app, samples: [sample(nil), sample(nil)])
        #expect(!probe.isReachable)
        #expect(probe.medianMs == nil)
        #expect(probe.jitterMs == nil)
        #expect(probe.statusCode == nil)
    }

    @Test func eachRoleKnowsItsHostAndPath() {
        #expect(EndpointRole.allCases.map(\.host) == ["claude.ai", "api.anthropic.com", "platform.claude.com"])
        #expect(EndpointRole.api.path == "/v1/models")
        #expect(EndpointRole.api.sampleCount > EndpointRole.app.sampleCount)
    }
}

@Suite struct RouteInfoTests {
    @Test func proxiesAndTunnelsAreRead() {
        let settings: [String: Any] = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890,
            "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 7890,
            "SOCKSEnable": 0, "SOCKSProxy": "127.0.0.1", "SOCKSPort": 7891,
            "ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "http://127.0.0.1/proxy.pac",
        ]
        let route = RouteInfo.parse(
            proxies: settings, primaryInterface: "en0",
            interfaces: [InterfaceInfo(name: "en0", ipv4: "192.168.1.5"), InterfaceInfo(name: "utun4", ipv4: "198.18.0.1"), InterfaceInfo(name: "utun2", ipv4: nil)])
        #expect(route.proxies.map(\.kind) == [.http, .https, .autoConfig])
        #expect(route.proxies.first == ProxySetting(kind: .http, host: "127.0.0.1", port: 7890))
        #expect(route.proxies.last?.url == "http://127.0.0.1/proxy.pac")
        #expect(route.tunnels.map(\.name) == ["utun4"])
        #expect(route.hasProxy)
        #expect(route.hasTunnel)
        #expect(!route.defaultRouteIsTunnel)
    }

    @Test func aTunnelThatTakesTheDefaultRoute() {
        let route = RouteInfo.parse(proxies: [:], primaryInterface: "utun5", interfaces: [InterfaceInfo(name: "utun5", ipv4: "10.0.0.2")])
        #expect(!route.hasProxy)
        #expect(route.defaultRouteIsTunnel)
        #expect(RouteInfo.parse(proxies: [:], primaryInterface: nil, interfaces: []) == RouteInfo())
    }

    @Test func fakeIPRange() {
        #expect(RouteInfo.isFakeIP("198.18.0.34"))
        #expect(RouteInfo.isFakeIP("198.19.255.1"))
        #expect(!RouteInfo.isFakeIP("198.20.0.1"))
        #expect(!RouteInfo.isFakeIP("180.176.224.30"))
        #expect(!RouteInfo.isFakeIP("2400:cb00::1"))
    }

    @Test func theSystemCanBeRead() {
        // Whatever this Mac has set, reading it must not fail.
        _ = SystemRoute.read()
    }
}

@Suite struct NetCheckEvaluatorTests {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func answered(_ ms: Int, status: Int = 401, challenged: Bool = false, blocked: Bool = false) -> ProbeSample {
        ProbeSample(answered: true, statusCode: status, challenged: challenged, regionBlocked: blocked,
                    metrics: TransferMetrics(totalMs: ms, networkProtocol: "h2", remoteAddress: "104.18.0.1"))
    }

    private func healthy() -> NetSnapshot {
        var snapshot = NetSnapshot(date: now, ip: "180.176.224.30", systemTimeZone: "Asia/Taipei")
        snapshot.webEgress = EgressInfo(host: "claude.ai", ip: "180.176.224.30", countryCode: "TW", colo: "TPE")
        snapshot.apiEgress = EgressInfo(host: "api.anthropic.com", ip: "180.176.224.30", countryCode: "TW", colo: "TPE")
        snapshot.endpoints = [
            EndpointProbe(role: .app, samples: [answered(160, status: 403, challenged: true), answered(170, status: 403, challenged: true), answered(150, status: 403, challenged: true)]),
            EndpointProbe(role: .api, samples: (0..<5).map { _ in answered(250) }),
            EndpointProbe(role: .console, samples: [answered(300, status: 200), answered(310, status: 200), answered(290, status: 200)]),
        ]
        snapshot.profile = IPProfile(ip: "180.176.224.30", asn: "AS38841", timezone: "Asia/Taipei", isHosting: false, isProxy: false, isMobile: false, isTorExit: false)
        snapshot.geo = [GeoSample(source: "ip-api.com", countryCode: "TW"), GeoSample(source: "ipwho.is", countryCode: "TW")]
        snapshot.blocklists = [BlocklistResult(zone: "a", state: .clean), BlocklistResult(zone: "b", state: .unavailable)]
        snapshot.leaks = LeakReport(dnsResolverIP: "1.1.1.1", dnsResolverCountry: "TW", udpAddress: "180.176.224.30")
        snapshot.status = StatusSummary(indicator: "none", description: "All Systems Operational")
        snapshot.route = RouteInfo()
        return snapshot
    }

    private func status(_ id: CheckID, _ snapshot: NetSnapshot) -> CheckStatus? { NetCheckEvaluator.evaluate(snapshot).result(id)?.status }

    @Test func aCleanNetworkIsSuitable() {
        let report = NetCheckEvaluator.evaluate(healthy())
        #expect(report.verdict == .suitable)
        #expect(report.results.count == CheckID.allCases.count)
        #expect(report.attention.isEmpty)
        #expect(report.result(.region)?.kind == .regionSupported(country: "TW"))
        #expect(report.result(.endpointApp)?.kind == .endpointChallenged(medianMs: 160))
        #expect(report.result(.apiAccess)?.kind == .apiAccepted(status: 401))
        #expect(report.result(.ipv6)?.kind == .ipv6None)
        #expect(report.result(.route)?.kind == .routeDirect)
        #expect(report.worst(in: .access) == .pass)
        #expect(NetCheckEvaluator.evaluate(NetSnapshot(date: now)).verdict == .unknown)
    }

    @Test func everyCheckBelongsToACategory() {
        for category in CheckCategory.allCases { #expect(CheckID.allCases.contains { $0.category == category }) }
    }

    @Test func anUnsupportedCountryIsUnsuitable() {
        var snapshot = healthy()
        snapshot.webEgress?.countryCode = "HK"
        let report = NetCheckEvaluator.evaluate(snapshot)
        #expect(report.verdict == .unsuitable)
        #expect(report.result(.region) == CheckResult(.region, .failure, .regionUnsupported(country: "HK")))
        #expect(report.attention.first?.id == .region)
    }

    @Test func anAPIThatRefusesTheRegionIsUnsuitable() {
        var snapshot = healthy()
        snapshot.endpoints[1] = EndpointProbe(role: .api, samples: [answered(90, status: 403, blocked: true)])
        let report = NetCheckEvaluator.evaluate(snapshot)
        #expect(report.verdict == .unsuitable)
        #expect(report.result(.apiAccess)?.kind == .apiRefusedRegion)
    }

    @Test func hostsThatDoNotAnswer() {
        var snapshot = healthy()
        let failed = ProbeSample(answered: false, errorCode: -1009)
        snapshot.endpoints[1] = EndpointProbe(role: .api, samples: [failed, failed])
        #expect(status(.apiAccess, snapshot) == .failure)
        #expect(status(.endpointAPI, snapshot) == .failure)
        #expect(NetCheckEvaluator.evaluate(snapshot).verdict == .unsuitable)

        snapshot.endpoints[1] = EndpointProbe(role: .api, samples: [answered(200), failed, answered(210)])
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.endpointAPI) == CheckResult(.endpointAPI, .warning, .endpointPartial(failed: 1, total: 3)))
        #expect(NetCheckEvaluator.evaluate(snapshot).verdict == .risky)
    }

    @Test func slowAndUnsteadyAnswers() {
        var snapshot = healthy()
        snapshot.endpoints[0] = EndpointProbe(role: .app, samples: [answered(3000, status: 200), answered(2600, status: 200), answered(2900, status: 200)])
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.endpointApp)?.kind == .endpointSlow(medianMs: 2900))
        snapshot.endpoints[0] = EndpointProbe(role: .app, samples: [answered(100, status: 200), answered(200, status: 200), answered(1900, status: 200)])
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.endpointApp)?.kind == .endpointUnsteady(jitterMs: 1800))
    }

    @Test func splitRoutingBetweenTheWebAndTheAPI() {
        var snapshot = healthy()
        snapshot.apiEgress = EgressInfo(host: "api.anthropic.com", ip: "9.9.9.9", countryCode: "US")
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.egressConsistency)?.kind == .egressSplit(web: "180.176.224.30", api: "9.9.9.9"))
        snapshot.apiEgress = nil
        #expect(status(.egressConsistency, snapshot) == .unavailable)
    }

    @Test func addressFlagsAndListingsAreWarnings() {
        var snapshot = healthy()
        snapshot.profile?.isHosting = true
        snapshot.profile?.isProxy = true
        snapshot.blocklists = [BlocklistResult(zone: "a", state: .listed), BlocklistResult(zone: "b", state: .listed), BlocklistResult(zone: "c", state: .clean)]
        let report = NetCheckEvaluator.evaluate(snapshot)
        #expect(report.verdict == .risky)
        #expect(report.result(.addressType)?.kind == .addressHosting)
        #expect(report.result(.proxyFlags)?.kind == .proxyListed)
        #expect(report.result(.blocklists)?.kind == .blocklistsListed(listed: 2, total: 3))
        snapshot.profile?.isTorExit = true
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.proxyFlags)?.kind == .torExit)
    }

    @Test func mobileAndWarpAreOnlyInformation() {
        var snapshot = healthy()
        snapshot.profile?.isMobile = true
        snapshot.webEgress?.warp = true
        #expect(status(.addressType, snapshot) == .info)
        #expect(status(.proxyFlags, snapshot) == .info)
        #expect(NetCheckEvaluator.evaluate(snapshot).verdict == .suitable)
    }

    @Test func leaksAndMismatchesAreWarnings() {
        var snapshot = healthy()
        snapshot.leaks = LeakReport(dnsResolverCountry: "cn", ipv6Address: "2001:db8::1", ipv6Country: "HK", udpAddress: "9.9.9.9")
        snapshot.geo.append(GeoSample(source: "x", countryCode: "JP"))
        snapshot.systemTimeZone = "America/New_York"
        let report = NetCheckEvaluator.evaluate(snapshot)
        #expect(report.verdict == .risky)
        #expect(report.result(.dns)?.kind == .dnsMismatch(resolver: "CN", address: "TW"))
        #expect(report.result(.ipv6)?.kind == .ipv6Mismatch(ipv6: "HK", address: "TW"))
        #expect(report.result(.udp)?.kind == .udpDifferent)
        #expect(report.result(.geoAgreement)?.kind == .geoDisagree(countries: ["JP", "TW"]))
        #expect(report.result(.timezone)?.kind == .timezoneMismatch(system: "America/New_York", address: "Asia/Taipei"))
        #expect(report.attention.allSatisfy { $0.status == .warning })
        #expect(report.worst(in: .leaks) == .warning)
    }

    @Test func timezonesWithTheSameClockAgree() {
        var snapshot = healthy()
        snapshot.systemTimeZone = "Asia/Shanghai"
        #expect(status(.timezone, snapshot) == .pass)
        snapshot.systemTimeZone = "Asia/Tokyo"
        #expect(status(.timezone, snapshot) == .warning)
        snapshot.profile?.timezone = nil
        #expect(status(.timezone, snapshot) == .unavailable)
    }

    @Test func theRouteIsOnlyEverInformation() {
        var snapshot = healthy()
        snapshot.route = RouteInfo(proxies: [ProxySetting(kind: .http, host: "127.0.0.1", port: 7890)])
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.route) == CheckResult(.route, .info, .routeSystemProxy))
        snapshot.route = RouteInfo(primaryInterface: "utun4", tunnels: [InterfaceInfo(name: "utun4", ipv4: "10.0.0.2")])
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.route)?.kind == .routeTunnel)
        snapshot.endpoints[1] = EndpointProbe(role: .api, samples: [ProbeSample(answered: true, statusCode: 401, metrics: TransferMetrics(totalMs: 50, remoteAddress: "198.18.0.34"))])
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.route)?.kind == .routeFakeIP)
        snapshot.route = nil
        #expect(status(.route, snapshot) == .unavailable)
    }

    @Test func statusPagesInformUnlessSevere() {
        var snapshot = healthy()
        snapshot.status = StatusSummary(indicator: "minor", description: "Partially Degraded Service")
        #expect(NetCheckEvaluator.evaluate(snapshot).result(.serviceStatus) == CheckResult(.serviceStatus, .info, .statusDegraded("Partially Degraded Service")))
        #expect(NetCheckEvaluator.evaluate(snapshot).verdict == .suitable)
        snapshot.status = StatusSummary(indicator: "major", description: "Major Outage")
        #expect(NetCheckEvaluator.evaluate(snapshot).verdict == .risky)
    }

    @Test func attentionComesWorstFirst() {
        var snapshot = healthy()
        snapshot.webEgress?.countryCode = "CN"
        snapshot.profile?.isHosting = true
        let attention = NetCheckEvaluator.evaluate(snapshot).attention
        #expect(attention.map(\.status.rank) == attention.map(\.status.rank).sorted(by: >))
        #expect(attention.first?.status == .failure)
    }
}

/// Answers each URL from a table, so a whole run can be checked without the network.
private struct FakeFetcher: NetCheckFetching {
    var answers: [String: (Int, String, [String: String])]

    func fetch(_ request: URLRequest) async throws -> FetchResult {
        let url = request.url!.absoluteString
        // The longest matching prefix wins, so a specific URL can override a general one.
        guard let (status, body, headers) = answers.filter({ url.hasPrefix($0.key) }).max(by: { $0.key.count < $1.key.count })?.value
        else { throw URLError(.cannotConnectToHost) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/2", headerFields: headers)!
        return FetchResult(data: Data(body.utf8), response: response, metrics: TransferMetrics(dnsMs: 5, connectMs: 20, tlsMs: 30, waitMs: 80, totalMs: 140, networkProtocol: "h2", remoteAddress: "104.18.1.1"))
    }
}

@Suite struct NetCheckRunnerTests {
    @Test func aFullRunGathersEverything() async {
        let trace = "ip=180.176.224.30\ncolo=TPE\nloc=TW\nwarp=off\nhttp=http/2\ntls=TLSv1.3\n"
        let summary = #"{"status":{"indicator":"none","description":"All Systems Operational"},"components":[{"name":"claude.ai","status":"operational"}],"incidents":[]}"#
        let fetcher = FakeFetcher(answers: [
            "https://claude.ai/cdn-cgi/trace": (200, trace, [:]),
            "https://api.anthropic.com/cdn-cgi/trace": (200, trace, [:]),
            "https://claude.ai/": (403, "Just a moment", ["cf-mitigated": "challenge"]),
            "https://api.anthropic.com/v1/models": (401, "{}", [:]),
            "https://platform.claude.com/": (200, "<html>", [:]),
            "https://status.claude.com/": (200, summary, [:]),
            "http://ip-api.com/json/180.176.224.30": (200, #"{"status":"success","country":"Taiwan","countryCode":"TW","isp":"kbro","as":"AS38841 kbro","mobile":false,"proxy":false,"hosting":false,"query":"180.176.224.30"}"#, [:]),
            "https://api.ipapi.is/": (200, #"{"ip":"180.176.224.30","timezone":"Asia/Taipei","company":"kbro","asn":"AS38841 kbro"}"#, [:]),
            "https://ipwho.is/180.176.224.30": (200, #"{"ip":"180.176.224.30","success":true,"country_code":"TW","country":"Taiwan"}"#, [:]),
            "https://ipwho.is/2400:cb00:1484:1024::6817:6198": (200, #"{"ip":"2400:cb00:1484:1024::6817:6198","success":true,"country_code":"TW","country":"Taiwan","connection":{"org":"Cloudflare"}}"#, [:]),
            "https://onionoo.torproject.org/": (200, #"{"relays":[]}"#, [:]),
            "https://cloudflare-dns.com/dns-query?name=30.224.176.180.bl.spamcop.net": (200, #"{"Status":0,"Answer":[{"data":"127.0.0.2"}]}"#, [:]),
            "https://cloudflare-dns.com/dns-query": (200, #"{"Status":3}"#, [:]),
        ])
        let runner = NetCheckRunner(
            fetcher: fetcher, txtLookup: { _ in ["2400:cb00:1484:1024::6817:6198"] }, stunLookup: { "180.176.224.30" },
            routeReader: { RouteInfo(primaryInterface: "en0") }, sampleGap: 0)
        let snapshot = await runner.run(now: Date(timeIntervalSince1970: 1_795_000_000))

        #expect(snapshot.ip == "180.176.224.30")
        #expect(snapshot.countryCode == "TW")
        #expect(snapshot.webEgress?.colo == "TPE")
        #expect(snapshot.apiEgress?.httpVersion == "http/2")
        #expect(snapshot.endpoints.map(\.role) == [.app, .api, .console])
        #expect(snapshot.endpoint(.api)?.samples.count == EndpointRole.api.sampleCount)
        #expect(snapshot.endpoint(.app)?.challenged == true)
        #expect(snapshot.endpoint(.api)?.medianMs == 140)
        #expect(snapshot.endpoint(.api)?.networkProtocol == "h2")
        #expect(snapshot.status?.isOperational == true)
        #expect(snapshot.status?.components.count == 1)
        #expect(snapshot.profile?.asn == "AS38841")
        #expect(snapshot.profile?.timezone == "Asia/Taipei")
        #expect(snapshot.profile?.isTorExit == false)
        #expect(snapshot.geo.count == 3)
        #expect(snapshot.blocklists.map(\.zone) == NetCheckParsers.blocklistZones)
        #expect(snapshot.blocklists.first(where: { $0.zone == "bl.spamcop.net" })?.state == .listed)
        #expect(snapshot.leaks.dnsResolverCountry == "TW")
        #expect(snapshot.leaks.dnsResolverOrg == "Cloudflare")
        #expect(snapshot.leaks.udpAddress == "180.176.224.30")
        #expect(snapshot.leaks.ipv6Address == nil)
        #expect(snapshot.route?.primaryInterface == "en0")
        // One blocklist lists it, so Claude is judged risky, and nothing else is wrong.
        let report = NetCheckEvaluator.evaluate(snapshot)
        #expect(report.verdict == .risky)
        #expect(report.attention.map(\.id) == [.blocklists])
    }

    @Test func blocklistsFallBackToAnotherResolver() async {
        let trace = "ip=180.176.224.30\nloc=TW\n"
        // The first DoH service cannot be reached, the second answers (and says "listed" for one list), the third is never needed.
        let fetcher = FakeFetcher(answers: [
            "https://claude.ai/cdn-cgi/trace": (200, trace, [:]),
            "https://1.1.1.1/dns-query?name=30.224.176.180.bl.spamcop.net": (200, #"{"Status":0,"Answer":[{"data":"127.0.0.2"}]}"#, [:]),
            "https://1.1.1.1/dns-query": (200, #"{"Status":3}"#, [:]),
        ])
        let runner = NetCheckRunner(fetcher: fetcher, txtLookup: { _ in [] }, stunLookup: { nil }, routeReader: { RouteInfo() }, sampleGap: 0)
        let snapshot = await runner.run()
        #expect(snapshot.blocklists.count == NetCheckParsers.blocklistZones.count)
        #expect(snapshot.blocklists.first(where: { $0.zone == "bl.spamcop.net" })?.state == .listed)
        #expect(snapshot.blocklists.filter { $0.state == .clean }.count == NetCheckParsers.blocklistZones.count - 1)
        // When no service answers, the lists are "not asked", never "clean".
        let none = NetCheckRunner(fetcher: FakeFetcher(answers: ["https://claude.ai/cdn-cgi/trace": (200, trace, [:])]), txtLookup: { _ in [] }, stunLookup: { nil }, routeReader: { RouteInfo() }, sampleGap: 0)
        let silent = await none.run()
        #expect(silent.blocklists.allSatisfy { $0.state == .unavailable })
        #expect(NetCheckEvaluator.evaluate(silent).result(.blocklists)?.status == .unavailable)
    }

    @Test func everythingDownStillReturnsASnapshot() async {
        let runner = NetCheckRunner(fetcher: FakeFetcher(answers: [:]), txtLookup: { _ in [] }, stunLookup: { nil }, routeReader: { RouteInfo() }, sampleGap: 0)
        let snapshot = await runner.run()
        #expect(snapshot.ip == nil)
        #expect(snapshot.endpoints.count == 3)
        #expect(snapshot.endpoints.allSatisfy { !$0.isReachable })
        let report = NetCheckEvaluator.evaluate(snapshot)
        #expect(report.verdict == .unsuitable)
        #expect(report.result(.apiAccess)?.kind == .apiUnreachable)
    }
}

@Suite struct NetCheckFormatTests {
    @Test func addressesAreMasked() {
        #expect(NetCheckFormat.maskedAddress("180.176.224.30") == "180.176.*.*")
        #expect(NetCheckFormat.maskedAddress("2400:cb00:1484:1024::6817:6198") == "2400:cb00:*")
        #expect(NetCheckFormat.maskedAddress("::1") == "1:*")
        #expect(NetCheckFormat.maskedAddress("garbage") == "garbage")
    }

    @Test func organizationsLoseTheirLegalForm() {
        #expect(NetCheckFormat.shortOrganization("Chunghwa Telecom Co., Ltd.") == "Chunghwa Telecom")
        #expect(NetCheckFormat.shortOrganization("Amazon.com, Inc.") == "Amazon.com")
        #expect(NetCheckFormat.shortOrganization("Cloudflare, Inc.") == "Cloudflare")
        #expect(NetCheckFormat.shortOrganization("Hetzner Online GmbH") == "Hetzner Online")
        #expect(NetCheckFormat.shortOrganization("Google LLC") == "Google")
        #expect(NetCheckFormat.shortOrganization("Comcast Cable Communications") == "Comcast Cable Communications")
        #expect(NetCheckFormat.shortOrganization("Ltd") == "Ltd")
    }

    @Test func flagsComeFromCountryCodes() {
        #expect(NetCheckFormat.flag("TW") == "🇹🇼")
        #expect(NetCheckFormat.flag("us") == "🇺🇸")
        #expect(NetCheckFormat.flag(nil) == "")
        #expect(NetCheckFormat.flag("T1") == "")
        #expect(NetCheckFormat.flag("TWN") == "")
    }
}
