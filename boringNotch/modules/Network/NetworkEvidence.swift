//
//  NetworkEvidence.swift
//  boringNotch
//
//  The evidence block of each check card: the measurements and lookups the result rests on, read straight from the snapshot, so a
//  verdict can always be traced to what was seen.
//

import NotchKit
import SwiftUI

/// A label and its value on one line.
private struct EvidenceRow: View {
    let label: Text
    let value: Text
    var tint: Color?

    init(_ label: Text, _ value: Text, tint: Color? = nil) {
        self.label = label
        self.value = value
        self.tint = tint
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            label.font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 170, alignment: .leading)
            value.font(.system(size: 12, weight: .medium)).foregroundStyle(tint ?? Color.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private func headerCell(_ key: LocalizedStringKey) -> some View {
    Text(key).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
}

struct NetworkEvidenceView: View {
    let id: CheckID
    let snapshot: NetSnapshot
    let reveal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Evidence").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            VStack(alignment: .leading, spacing: 6) {
                rows
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    // MARK: Helpers

    private func address(_ value: String?) -> String {
        guard let value else { return "—" }
        return reveal ? value : NetCheckFormat.maskedAddress(value)
    }

    private func text(_ value: String?) -> Text { Text(verbatim: value.flatMap { $0.isEmpty ? nil : $0 } ?? "—") }

    private func yesNo(_ value: Bool?) -> Text {
        switch value {
        case true?: return Text("Yes")
        case false?: return Text("No")
        case nil: return Text(verbatim: "—")
        }
    }

    private func offset(_ identifier: String?) -> String {
        guard let identifier, let zone = TimeZone(identifier: identifier) else { return identifier ?? "—" }
        let seconds = zone.secondsFromGMT(for: snapshot.date)
        let sign = seconds < 0 ? "−" : "+"
        let hours = abs(seconds) / 3600
        let minutes = abs(seconds) % 3600 / 60
        return "\(identifier) (UTC\(sign)\(hours)\(minutes == 0 ? "" : ":" + String(format: "%02d", minutes)))"
    }

    // MARK: Rows for each check

    @ViewBuilder private var rows: some View {
        switch id {
        case .region: region
        case .apiAccess: apiAccess
        case .egressConsistency: egressConsistency
        case .endpointApp: endpoint(.app)
        case .endpointAPI: endpoint(.api)
        case .endpointConsole: endpoint(.console)
        case .addressType: addressType
        case .proxyFlags: proxyFlags
        case .geoAgreement: geoAgreement
        case .timezone: timezone
        case .dns: dns
        case .ipv6: ipv6
        case .udp: udp
        case .route: route
        case .blocklists: blocklists
        case .serviceStatus: serviceStatus
        }
    }

    // MARK: Access

    @ViewBuilder private var region: some View {
        let code = snapshot.countryCode
        EvidenceRow(Text("Exit country"), Text(verbatim: code.map(NetworkText.flaggedCountry) ?? "—"))
        EvidenceRow(Text("Cloudflare data centre"), text(snapshot.webEgress?.colo))
        EvidenceRow(Text("On Anthropic's list"), yesNo(code.map { SupportedRegions.supports(countryCode: $0) }))
        EvidenceRow(Text("List copied on"), text(SupportedRegions.copiedOn))
        Link("Anthropic's list of supported countries", destination: URL(string: SupportedRegions.sourceURL)!).font(.system(size: 12))
    }

    @ViewBuilder private var apiAccess: some View {
        let probe = snapshot.endpoint(.api)
        EvidenceRow(Text("Host"), text(EndpointRole.api.host))
        EvidenceRow(Text("HTTP status"), text(probe?.statusCode.map(String.init)))
        EvidenceRow(Text("Region refused"), yesNo(probe.map(\.regionBlocked)), tint: probe?.regionBlocked == true ? .red : nil)
        EvidenceRow(Text("Cloudflare check page"), yesNo(probe.map(\.challenged)))
        EvidenceRow(Text("Requests answered"), Text(verbatim: probe.map { "\($0.answeredCount) / \($0.samples.count)" } ?? "—"))
    }

    @ViewBuilder private var egressConsistency: some View {
        ForEach([snapshot.webEgress, snapshot.apiEgress].compactMap { $0 }, id: \.host) { egress in
            EvidenceRow(
                Text(verbatim: egress.host),
                Text(verbatim: [address(egress.ip), egress.countryCode.map(NetworkText.flaggedCountry), egress.colo,
                                [egress.httpVersion, egress.tlsVersion].compactMap { $0 }.joined(separator: " · ")]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")))
        }
        if snapshot.webEgress == nil || snapshot.apiEgress == nil {
            Text("A trace did not answer.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    // MARK: Connection

    @ViewBuilder private func endpoint(_ role: EndpointRole) -> some View {
        if let probe = snapshot.endpoint(role) {
            let remote = probe.remoteAddress
            let fake = remote.map(RouteInfo.isFakeIP) == true
            EvidenceRow(Text("Requests answered"), Text(verbatim: "\(probe.answeredCount) / \(probe.samples.count)"),
                        tint: probe.failedCount > 0 ? Color.coveWarning : nil)
            EvidenceRow(Text("Total time"), Text(verbatim: probe.times.isEmpty ? "—"
                : "\(probe.minMs ?? 0) / \(probe.medianMs ?? 0) / \(probe.maxMs ?? 0) ms"))
            Text("Fastest / median / slowest").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.leading, 180)
            EvidenceRow(Text("Spread"), Text(verbatim: NetworkText.milliseconds(probe.jitterMs)))
            EvidenceRow(Text("Protocol"), text(probe.networkProtocol))
            EvidenceRow(Text("Connected to"), Text(verbatim: remote.map { fake ? "\($0)  (" + String(localized: "a fake address from a proxy") + ")" : address($0) } ?? "—"))
            if probe.regionBlocked { EvidenceRow(Text("Region refused"), Text("Yes"), tint: .red) }
            if fake {
                Text("The connection goes to a proxy's fake address, so the lookup and handshake times measure the path to your proxy, not to Anthropic.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            samplesTable(probe)
        } else {
            Text("No request was made.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func samplesTable(_ probe: EndpointProbe) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
            GridRow {
                headerCell("Request"); headerCell("HTTP"); headerCell("Total"); headerCell("DNS")
                headerCell("TCP"); headerCell("TLS"); headerCell("First byte")
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(probe.samples.indices, id: \.self) { index in
                let sample = probe.samples[index]
                GridRow {
                    Text("\(index + 1)").font(.system(size: 11)).foregroundStyle(.secondary)
                    if sample.answered {
                        Text(verbatim: sample.statusCode.map(String.init) ?? "—")
                        Text(verbatim: NetworkText.milliseconds(sample.metrics?.totalMs))
                        Text(verbatim: NetworkText.milliseconds(sample.metrics?.dnsMs))
                        Text(verbatim: NetworkText.milliseconds(sample.metrics?.connectMs))
                        Text(verbatim: NetworkText.milliseconds(sample.metrics?.tlsMs))
                        Text(verbatim: NetworkText.milliseconds(sample.metrics?.waitMs))
                    } else {
                        Text(verbatim: String(localized: "Failed") + (sample.errorCode.map { " (\($0))" } ?? ""))
                            .foregroundStyle(.red).gridCellColumns(6)
                    }
                }
                .font(.system(size: 11, design: .monospaced))
            }
        }
    }

    // MARK: Address

    @ViewBuilder private var addressType: some View {
        let profile = snapshot.profile
        EvidenceRow(Text("Network"), text([profile?.asn, profile?.organization].compactMap { $0 }.joined(separator: " · ")))
        EvidenceRow(Text("Host name"), text(profile?.hostname))
        EvidenceRow(Text("Data centre"), yesNo(profile?.isHosting), tint: profile?.isHosting == true ? Color.coveWarning : nil)
        EvidenceRow(Text("Mobile network"), yesNo(profile?.isMobile))
        Text("From ip-api.com. A lookup database's guess, not Anthropic's view.").font(.system(size: 11)).foregroundStyle(.secondary)
    }

    @ViewBuilder private var proxyFlags: some View {
        let profile = snapshot.profile
        EvidenceRow(Text("Listed as a proxy"), yesNo(profile?.isProxy), tint: profile?.isProxy == true ? Color.coveWarning : nil)
        EvidenceRow(Text("Tor exit node"), yesNo(profile?.isTorExit), tint: profile?.isTorExit == true ? Color.coveWarning : nil)
        EvidenceRow(Text("Cloudflare WARP"), yesNo(snapshot.webEgress.map(\.warp)))
        Text("Proxy flag from ip-api.com, Tor list from the Tor Project, WARP from Cloudflare's trace.").font(.system(size: 11)).foregroundStyle(.secondary)
    }

    @ViewBuilder private var geoAgreement: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
            GridRow { headerCell("Source"); headerCell("Place"); headerCell("Country"); headerCell("Coordinates") }
            Divider().gridCellUnsizedAxes(.horizontal)
            if let egress = snapshot.webEgress {
                GridRow {
                    Text(verbatim: "Cloudflare")
                    Text(verbatim: egress.colo.map { String(localized: "Data centre") + " " + $0 } ?? "—")
                    Text(verbatim: egress.countryCode.map(NetworkText.flaggedCountry) ?? "—")
                    Text(verbatim: "—")
                }
            }
            ForEach(snapshot.geo.indices, id: \.self) { index in
                let geo = snapshot.geo[index]
                GridRow {
                    Text(verbatim: geo.source)
                    Text(verbatim: geo.placeName.isEmpty ? "—" : geo.placeName)
                    Text(verbatim: geo.countryCode.map(NetworkText.flaggedCountry) ?? geo.country ?? "—")
                    Text(verbatim: coordinates(geo))
                }
            }
        }
        .font(.system(size: 11))
    }

    private func coordinates(_ geo: GeoSample) -> String {
        guard let latitude = geo.latitude, let longitude = geo.longitude else { return "—" }
        return String(format: "%.2f, %.2f", latitude, longitude)
    }

    @ViewBuilder private var timezone: some View {
        EvidenceRow(Text("This Mac"), Text(verbatim: offset(snapshot.systemTimeZone)))
        EvidenceRow(Text("The address implies"), Text(verbatim: offset(snapshot.profile?.timezone)))
    }

    // MARK: Leaks

    @ViewBuilder private var dns: some View {
        let leaks = snapshot.leaks
        EvidenceRow(Text("Resolver"), Text(verbatim: address(leaks.dnsResolverIP)))
        EvidenceRow(Text("Operator"), text(leaks.dnsResolverOrg))
        EvidenceRow(Text("Resolver located in"), Text(verbatim: leaks.dnsResolverCountry.map(NetworkText.flaggedCountry) ?? "—"))
        EvidenceRow(Text("Exit address located in"), Text(verbatim: snapshot.countryCode.map(NetworkText.flaggedCountry) ?? "—"))
        Text("Asked through the system resolver for the TXT record of o-o.myaddr.l.google.com, which answers with the resolver that reached Google.")
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var ipv6: some View {
        let leaks = snapshot.leaks
        EvidenceRow(Text("IPv6 address"), Text(verbatim: leaks.ipv6Address.map(address) ?? String(localized: "None")))
        if leaks.ipv6Address != nil {
            EvidenceRow(Text("IPv6 exits in"), Text(verbatim: leaks.ipv6Country.map(NetworkText.flaggedCountry) ?? "—"))
            EvidenceRow(Text("IPv4 exits in"), Text(verbatim: snapshot.countryCode.map(NetworkText.flaggedCountry) ?? "—"))
        }
        Text("Asked api6.ipify.org, which can only be reached over IPv6.").font(.system(size: 11)).foregroundStyle(.secondary)
    }

    @ViewBuilder private var udp: some View {
        EvidenceRow(Text("STUN server"), text("stun.cloudflare.com:3478"))
        EvidenceRow(Text("Address seen over UDP"), Text(verbatim: address(snapshot.leaks.udpAddress)))
        EvidenceRow(Text("Address seen over web traffic"), Text(verbatim: address(snapshot.ip)))
        EvidenceRow(Text("Same"), yesNo(snapshot.leaks.udpAddress.flatMap { udp in snapshot.ip.map { $0 == udp } }))
    }

    // MARK: Route

    @ViewBuilder private var route: some View {
        if let route = snapshot.route {
            EvidenceRow(Text("Traffic leaves through"), Text(verbatim: route.primaryInterface.map { $0 + (route.defaultRouteIsTunnel ? "  (" + String(localized: "a tunnel") + ")" : "") } ?? "—"))
            EvidenceRow(
                Text("Tunnel interfaces"),
                Text(verbatim: route.tunnels.isEmpty ? String(localized: "None") : route.tunnels.map { "\($0.name)  \($0.ipv4 ?? "")" }.joined(separator: ", ")))
            if route.proxies.isEmpty {
                EvidenceRow(Text("System proxy settings"), Text("Not used"))
            } else {
                ForEach(route.proxies.indices, id: \.self) { index in
                    EvidenceRow(Text(index == 0 ? LocalizedStringKey("System proxy settings") : ""), Text(verbatim: describe(route.proxies[index])))
                }
            }
            let hosts = snapshot.endpoints.filter { $0.remoteAddress.map(RouteInfo.isFakeIP) == true }.map(\.host)
            EvidenceRow(Text("Hosts answered with fake addresses"), hosts.isEmpty ? Text("None") : Text(verbatim: hosts.joined(separator: ", ")))
            EvidenceRow(Text("Requests through a system proxy"), yesNo(snapshot.endpoints.contains(where: \.anyViaProxy)))
            Text("A proxy in TUN mode (Clash, Surge and the like) catches your traffic on a virtual network interface and answers DNS with fake addresses in 198.18.0.0/15 so that it can take the connections over. Nothing needs to be set in System Settings → Network → Proxies. A browser with its own proxy settings does not have to follow the same route.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("The system settings could not be read.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func describe(_ proxy: ProxySetting) -> String {
        switch proxy.kind {
        case .http: return "HTTP  \(proxy.host ?? ""):\(proxy.port.map(String.init) ?? "")"
        case .https: return "HTTPS  \(proxy.host ?? ""):\(proxy.port.map(String.init) ?? "")"
        case .socks: return "SOCKS  \(proxy.host ?? ""):\(proxy.port.map(String.init) ?? "")"
        case .autoConfig: return "PAC  \(proxy.url ?? "")"
        case .autoDiscovery: return String(localized: "Automatic proxy discovery")
        }
    }

    // MARK: Reputation and status

    private static let blocklistNames: [String: String] = [
        "bl.spamcop.net": "SpamCop", "dnsbl.dronebl.org": "DroneBL", "psbl.surriel.com": "Passive Spam Block List",
        "all.s5h.net": "s5h.net", "b.barracudacentral.org": "Barracuda Reputation",
    ]

    @ViewBuilder private var blocklists: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
            GridRow { headerCell("Blocklist"); headerCell("Zone"); headerCell("Result") }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(snapshot.blocklists, id: \.zone) { list in
                GridRow {
                    Text(verbatim: Self.blocklistNames[list.zone] ?? list.zone)
                    Text(verbatim: list.zone).foregroundStyle(.secondary)
                    switch list.state {
                    case .clean: Text("Not listed").foregroundStyle(.green)
                    case .listed: Text("Listed").foregroundStyle(Color.coveWarning)
                    case .unavailable: Text("No answer").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.system(size: 11))
        Text("Asked over DNS-over-HTTPS (Google or Cloudflare, whichever answers). Spamhaus is left out: it refuses public resolvers, so it cannot be asked this way.")
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func componentText(_ status: String) -> (String, Color) {
        switch status {
        case "operational": return (String(localized: "Operational"), .green)
        case "degraded_performance": return (String(localized: "Degraded performance"), Color.coveWarning)
        case "partial_outage": return (String(localized: "Partial outage"), Color.coveWarning)
        case "major_outage": return (String(localized: "Major outage"), .red)
        case "under_maintenance": return (String(localized: "Under maintenance"), Color.effectiveAccent)
        default: return (status, .gray)
        }
    }

    private func incidentText(_ status: String) -> String {
        switch status {
        case "investigating": return String(localized: "Investigating")
        case "identified": return String(localized: "Identified")
        case "monitoring": return String(localized: "Monitoring")
        default: return status
        }
    }

    @ViewBuilder private var serviceStatus: some View {
        if let status = snapshot.status {
            EvidenceRow(Text("Overall"), text(status.description))
            ForEach(status.components.indices, id: \.self) { index in
                let component = status.components[index]
                let (label, color) = componentText(component.status)
                EvidenceRow(Text(verbatim: component.name), Text(verbatim: label), tint: color)
            }
            ForEach(status.incidents.indices, id: \.self) { index in
                let incident = status.incidents[index]
                EvidenceRow(Text(index == 0 ? LocalizedStringKey("Open incidents") : ""), Text(verbatim: "\(incident.name)  ·  \(incidentText(incident.status))"))
            }
            Link("status.claude.com", destination: URL(string: "https://status.claude.com")!).font(.system(size: 12))
        } else {
            Text("The status page did not answer.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}
