import Foundation

/// Turning what the lookup services send back into the plain values of `NetCheckModels`. All of these are pure, so a changed
/// reply format shows up as a failing test instead of an empty card.
public enum NetCheckParsers {
    // MARK: Cloudflare trace

    /// `https://<host>/cdn-cgi/trace` answers with `key=value` lines; `ip`, `loc`, `colo`, `warp`, `http` and `tls` are the ones that matter.
    public static func trace(_ text: String, host: String = "") -> EgressInfo? {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            fields[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        guard let ip = fields["ip"], !ip.isEmpty else { return nil }
        let loc = fields["loc"].flatMap { $0.count == 2 ? $0.uppercased() : nil }
        return EgressInfo(
            host: host, ip: ip, countryCode: loc, colo: fields["colo"], warp: fields["warp"].map { $0 != "off" } ?? false,
            httpVersion: fields["http"], tlsVersion: fields["tls"])
    }

    // MARK: Address lookups

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }

    private static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let string = value as? String { return Double(string) }
        return nil
    }

    /// ip-api.com (`fields=status,country,countryCode,regionName,city,lat,lon,isp,as,mobile,proxy,hosting,query`). Plain http,
    /// and the only free source here that says whether an address is a hosting range or a known proxy.
    public static func ipAPICom(_ data: Data) -> (GeoSample, IPProfile)? {
        guard let json = object(data), text(json["status"]) == "success", let ip = text(json["query"]) else { return nil }
        let geo = GeoSample(
            source: "ip-api.com", countryCode: text(json["countryCode"])?.uppercased(), country: text(json["country"]),
            region: text(json["regionName"]), city: text(json["city"]), latitude: number(json["lat"]), longitude: number(json["lon"]))
        let asField = text(json["as"])
        let asn = asField.flatMap { $0.split(separator: " ").first.map(String.init) }
        let profile = IPProfile(
            ip: ip, asn: asn, organization: text(json["isp"]), isHosting: json["hosting"] as? Bool,
            isProxy: json["proxy"] as? Bool, isMobile: json["mobile"] as? Bool)
        return (geo, profile)
    }

    /// api.ipapi.is: ASN, company, reverse DNS and the time zone. It names the country but gives no code.
    public static func ipAPIIs(_ data: Data) -> (GeoSample, IPProfile)? {
        guard let json = object(data), let ip = text(json["ip"]), json["error"] == nil else { return nil }
        let geo = GeoSample(
            source: "ipapi.is", country: text(json["country"]), region: text(json["region"]), city: text(json["city"]),
            latitude: number(json["lat"]), longitude: number(json["lon"]))
        let asn = text(json["asn"]).flatMap { $0.split(separator: " ").first.map(String.init) }
        let profile = IPProfile(
            ip: ip, asn: asn, organization: text(json["company"]), hostname: text(json["hostname"]), timezone: text(json["timezone"]))
        return (geo, profile)
    }

    /// ipwho.is: country code, city and coordinates.
    public static func ipWhoIs(_ data: Data) -> (GeoSample, IPProfile)? {
        guard let json = object(data), json["success"] as? Bool == true, let ip = text(json["ip"]) else { return nil }
        let geo = GeoSample(
            source: "ipwho.is", countryCode: text(json["country_code"])?.uppercased(), country: text(json["country"]),
            region: text(json["region"]), city: text(json["city"]), latitude: number(json["latitude"]),
            longitude: number(json["longitude"]))
        var timezone: String?
        if let tz = json["timezone"] as? [String: Any] { timezone = text(tz["id"]) }
        let connection = json["connection"] as? [String: Any]
        let asn = (connection?["asn"] as? Int).map { "AS\($0)" }
        let profile = IPProfile(ip: ip, asn: asn, organization: text(connection?["org"]) ?? text(connection?["isp"]), timezone: timezone)
        return (geo, profile)
    }

    /// Onionoo `details?search=<ip>&fields=flags`: the address is a Tor exit when a relay with the `Exit` flag has it.
    public static func torExit(_ data: Data) -> Bool? {
        guard let json = object(data), let relays = json["relays"] as? [[String: Any]] else { return nil }
        return relays.contains { ($0["flags"] as? [String])?.contains("Exit") == true }
    }

    // MARK: Blocklists

    /// Lists that answer public resolvers and gave the expected reply for the `127.0.0.2` test entry. Spamhaus refuses public
    /// resolvers (and answers `127.255.255.254`), and Manitu did not list its test entry, so neither is here.
    public static let blocklistZones = [
        "bl.spamcop.net", "dnsbl.dronebl.org", "psbl.surriel.com", "all.s5h.net", "b.barracudacentral.org",
    ]

    /// DNS-over-HTTPS services that answer in JSON, tried in this order until one gives a usable answer. Cloudflare comes twice, by name
    /// and by address, because the name alone cannot always be resolved or reached (a proxy's rules, a broken lookup) while the address can.
    public static let dohEndpoints = [
        "https://dns.google/resolve", "https://1.1.1.1/dns-query", "https://cloudflare-dns.com/dns-query",
    ]

    /// `4.3.2.1.<zone>` for `1.2.3.4`. IPv6 has no common list, so it returns nil.
    public static func blocklistName(ip: String, zone: String) -> String? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return nil }
        return parts.reversed().joined(separator: ".") + "." + zone
    }

    /// A DNS-over-HTTPS JSON answer for one list: NXDOMAIN is clean, a `127.0.0.x` answer is a listing, and `127.255.255.x` is the
    /// usual "you may not ask me" reply.
    public static func blocklistState(_ data: Data) -> BlocklistState {
        guard let json = object(data), let status = json["Status"] as? Int else { return .unavailable }
        if status == 3 { return .clean }
        guard status == 0 else { return .unavailable }
        let answers = (json["Answer"] as? [[String: Any]])?.compactMap { text($0["data"]) } ?? []
        if answers.isEmpty { return .clean }
        if answers.contains(where: { $0.hasPrefix("127.255.255.") }) { return .unavailable }
        return answers.contains(where: { $0.hasPrefix("127.") }) ? .listed : .unavailable
    }

    // MARK: Status page

    /// Statuspage's `/api/v2/summary.json`: the overall indicator, the components that stand on their own, and the incidents that are
    /// not resolved. Components that only sit inside a group (the cloud-platform ones) are left out.
    public static func statusSummary(_ data: Data) -> StatusSummary? {
        guard let json = object(data), let status = json["status"] as? [String: Any], let indicator = text(status["indicator"]) else {
            return nil
        }
        let components = (json["components"] as? [[String: Any]] ?? []).compactMap { entry -> StatusComponent? in
            guard let name = text(entry["name"]), let state = text(entry["status"]), entry["group_id"] == nil || entry["group_id"] is NSNull,
                  entry["group"] as? Bool != true else { return nil }
            return StatusComponent(name: name, status: state)
        }
        let incidents = (json["incidents"] as? [[String: Any]] ?? []).compactMap { entry -> StatusIncident? in
            guard let name = text(entry["name"]), let state = text(entry["status"]), state != "resolved" else { return nil }
            return StatusIncident(name: name, status: state, impact: text(entry["impact"]) ?? "none")
        }
        return StatusSummary(indicator: indicator, description: text(status["description"]) ?? "", components: components, incidents: incidents)
    }

    // MARK: Probes

    /// Reads one answer from a Claude host. A Cloudflare check page (`cf-mitigated: challenge`) is what any non-browser client may get
    /// from the web hosts, so it is reported but never counted against the address. A 403 from the API host that is not a check page
    /// is the region refusal.
    public static func sample(role: EndpointRole, status: Int, headers: [String: String], body: Data, metrics: TransferMetrics?) -> ProbeSample {
        let lowered = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value.lowercased()) })
        let challenged = lowered["cf-mitigated"] == "challenge"
        var blocked = false
        if role == .api, !challenged {
            let bodyText = String(decoding: body.prefix(4096), as: UTF8.self).lowercased()
            blocked = status == 403 || bodyText.contains("request not allowed") || bodyText.contains("unsupported_country")
        }
        return ProbeSample(answered: true, statusCode: status, challenged: challenged, regionBlocked: blocked, metrics: metrics)
    }

    // MARK: STUN

    /// A STUN Binding request (RFC 5389): 20 bytes, no attributes.
    public static func stunRequest(transactionID: [UInt8]) -> Data {
        precondition(transactionID.count == 12)
        var data = Data([0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42])
        data.append(contentsOf: transactionID)
        return data
    }

    /// The address from the XOR-MAPPED-ADDRESS (or plain MAPPED-ADDRESS) of a Binding success response.
    public static func stunMappedAddress(_ data: Data, transactionID: [UInt8]) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count >= 20, bytes[0] == 0x01, bytes[1] == 0x01, Array(bytes[8..<20]) == transactionID else { return nil }
        let cookie: [UInt8] = [0x21, 0x12, 0xA4, 0x42]
        var index = 20
        while index + 4 <= bytes.count {
            let type = Int(bytes[index]) << 8 | Int(bytes[index + 1])
            let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            let start = index + 4
            guard start + length <= bytes.count else { return nil }
            if type == 0x0020 || type == 0x0001, length >= 8 {
                let family = bytes[start + 1]
                let xor = type == 0x0020
                if family == 0x01, length >= 8 {
                    var address = Array(bytes[(start + 4)..<(start + 8)])
                    if xor { address = zip(address, cookie).map { $0 ^ $1 } }
                    return address.map(String.init).joined(separator: ".")
                }
                if family == 0x02, length >= 20 {
                    var address = Array(bytes[(start + 4)..<(start + 20)])
                    if xor { address = zip(address, cookie + transactionID).map { $0 ^ $1 } }
                    return ipv6String(address)
                }
            }
            index = start + length + ((4 - length % 4) % 4)
        }
        return nil
    }

    private static func ipv6String(_ bytes: [UInt8]) -> String? {
        guard bytes.count == 16 else { return nil }
        var address = in6_addr()
        withUnsafeMutableBytes(of: &address) { $0.copyBytes(from: bytes) }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    // MARK: DNS

    /// The resolver address in the TXT answer of `o-o.myaddr.l.google.com`. Google can add a second string about the client subnet,
    /// so the first string that is an address wins.
    public static func resolverAddress(fromTXT strings: [String]) -> String? {
        strings.map { $0.trimmingCharacters(in: .whitespaces) }.first(where: isIPAddress)
    }

    public static func isIPAddress(_ string: String) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, string, &v4) == 1 || inet_pton(AF_INET6, string, &v6) == 1
    }
}
