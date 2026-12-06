//
//  NetworkSummary.swift
//  boringNotch
//
//  The short answer as six small cards, each a few rows of "what" and a coloured pill saying how it went. The notch tab and the
//  details window's overview draw the same cards; the window's are bigger and open the page of their group.
//

import NotchKit
import SwiftUI

struct SummaryRow: Identifiable {
    let id: String
    let label: String
    let value: String
    /// How it went. `nil` is a plain value with no judgement (a city, a network name).
    let status: CheckStatus?
}

struct SummaryCard: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let category: CheckCategory
    let rows: [SummaryRow]
}

enum NetworkSummary {
    static func cards(_ snapshot: NetSnapshot, _ report: NetReport) -> [SummaryCard] {
        func status(_ id: CheckID) -> CheckStatus { report.result(id)?.status ?? .unavailable }
        func kind(_ id: CheckID) -> ResultKind { report.result(id)?.kind ?? .unknown }
        let profile = snapshot.profile
        let dash = "—"

        // Exit IP
        let region = snapshot.countryCode.map(NetworkText.flaggedCountry) ?? dash
        let type: String
        switch kind(.addressType) {
        case .addressHosting: type = String(localized: "Data centre")
        case .addressMobile: type = String(localized: "Mobile")
        case .addressResidential: type = String(localized: "Residential / ISP")
        default: type = dash
        }
        let network = [profile?.asn, profile?.organization.map(NetCheckFormat.shortOrganization)].compactMap { $0 }.joined(separator: " · ")
        let city = snapshot.geo.compactMap(\.city).first
        let exit = SummaryCard(id: "exit", title: String(localized: "Exit IP"), symbol: "mappin.and.ellipse", category: .address, rows: [
            SummaryRow(id: "region", label: String(localized: "Region"), value: region, status: status(.region)),
            SummaryRow(id: "type", label: String(localized: "Type"), value: type, status: status(.addressType)),
            SummaryRow(id: "network", label: String(localized: "Network"), value: network.isEmpty ? dash : network, status: nil),
            SummaryRow(id: "city", label: String(localized: "City"), value: city ?? dash, status: nil),
        ])

        // Security
        let proxy: String
        switch kind(.proxyFlags) {
        case .proxyListed: proxy = String(localized: "Listed")
        case .torExit: proxy = String(localized: "Exit node")
        case .warpOn: proxy = String(localized: "WARP on")
        case .proxyNone: proxy = String(localized: "Not detected")
        default: proxy = dash
        }
        let tor: (String, CheckStatus) = {
            switch profile?.isTorExit {
            case true?: return (String(localized: "Exit node"), .warning)
            case false?: return (String(localized: "Not detected"), .pass)
            case nil: return (dash, .unavailable)
            }
        }()
        let lists: String
        switch kind(.blocklists) {
        case .blocklistsClean: lists = String(localized: "Not listed")
        case .blocklistsListed(let listed, let total): lists = String(localized: "Listed on \(listed) of \(total)")
        default: lists = dash
        }
        let security = SummaryCard(id: "security", title: String(localized: "Security"), symbol: "shield.lefthalf.filled", category: .reputation, rows: [
            SummaryRow(id: "proxy", label: String(localized: "Proxy / VPN"), value: proxy, status: status(.proxyFlags)),
            SummaryRow(id: "tor", label: String(localized: "Tor"), value: tor.0, status: tor.1),
            SummaryRow(id: "lists", label: String(localized: "Blocklists"), value: lists, status: status(.blocklists)),
        ])

        // Availability
        func endpoint(_ role: EndpointRole, _ id: CheckID) -> SummaryRow {
            let probe = snapshot.endpoint(role)
            let value: String
            switch kind(id) {
            case .endpointDown: value = String(localized: "Unreachable")
            case .endpointPartial(let failed, let total): value = String(localized: "\(failed)/\(total) failed")
            default: value = probe?.medianMs.map { "\($0) ms" } ?? dash
            }
            return SummaryRow(id: role.rawValue, label: role.host, value: value, status: status(id))
        }
        let availability = SummaryCard(id: "availability", title: String(localized: "Availability"), symbol: "bolt.horizontal", category: .connection, rows: [
            endpoint(.app, .endpointApp), endpoint(.api, .endpointAPI), endpoint(.console, .endpointConsole),
        ])

        // Leaks
        let dns: String
        switch kind(.dns) {
        case .dnsMatch(let code): dns = NetworkText.country(code)
        case .dnsMismatch(let resolver, _): dns = NetworkText.country(resolver)
        default: dns = dash
        }
        let ipv6: String
        switch kind(.ipv6) {
        case .ipv6None: ipv6 = String(localized: "Not in use")
        case .ipv6Match(let code): ipv6 = NetworkText.country(code)
        case .ipv6Mismatch(let code, _): ipv6 = NetworkText.country(code)
        default: ipv6 = dash
        }
        let udp: String
        switch kind(.udp) {
        case .udpSame: udp = String(localized: "Same address")
        case .udpDifferent: udp = String(localized: "Different address")
        default: udp = dash
        }
        let leaks = SummaryCard(id: "leaks", title: String(localized: "Leaks"), symbol: "drop", category: .leaks, rows: [
            SummaryRow(id: "dns", label: String(localized: "DNS"), value: dns, status: status(.dns)),
            SummaryRow(id: "ipv6", label: String(localized: "IPv6"), value: ipv6, status: status(.ipv6)),
            SummaryRow(id: "udp", label: String(localized: "UDP"), value: udp, status: status(.udp)),
        ])

        // Consistency
        let timezone: String
        switch kind(.timezone) {
        case .timezoneMatch: timezone = String(localized: "Match")
        case .timezoneMismatch: timezone = String(localized: "Mismatch")
        default: timezone = dash
        }
        let exits: String
        switch kind(.egressConsistency) {
        case .egressSame: exits = String(localized: "Same")
        case .egressSplit: exits = String(localized: "Different")
        default: exits = dash
        }
        let sources: String
        switch kind(.geoAgreement) {
        case .geoAgree: sources = String(localized: "Agree")
        case .geoDisagree: sources = String(localized: "Disagree")
        default: sources = dash
        }
        let consistency = SummaryCard(id: "consistency", title: String(localized: "Consistency"), symbol: "equal.circle", category: .access, rows: [
            SummaryRow(id: "timezone", label: String(localized: "Time zone"), value: timezone, status: status(.timezone)),
            SummaryRow(id: "exits", label: String(localized: "Web and API exit"), value: exits, status: status(.egressConsistency)),
            SummaryRow(id: "sources", label: String(localized: "Location sources"), value: sources, status: status(.geoAgreement)),
        ])

        // Route and status
        let api: String
        switch kind(.apiAccess) {
        case .apiAccepted: api = String(localized: "Accepted")
        case .apiRefusedRegion: api = String(localized: "Refused")
        case .apiChallenged: api = String(localized: "Check page")
        case .apiUnreachable: api = String(localized: "Unreachable")
        default: api = dash
        }
        let claude: String
        switch kind(.serviceStatus) {
        case .statusOperational: claude = String(localized: "Operational")
        case .statusDegraded: claude = String(localized: "Degraded")
        case .statusMajor: claude = String(localized: "Outage")
        default: claude = dash
        }
        let route: String
        switch kind(.route) {
        case .routeFakeIP: route = String(localized: "Proxy")
        case .routeTunnel: route = String(localized: "VPN / tunnel")
        case .routeSystemProxy: route = String(localized: "System proxy")
        case .routeDirect: route = String(localized: "Direct")
        default: route = dash
        }
        let more = SummaryCard(id: "route", title: String(localized: "Route and status"), symbol: "arrow.triangle.branch", category: .route, rows: [
            SummaryRow(id: "api", label: String(localized: "API access"), value: api, status: status(.apiAccess)),
            SummaryRow(id: "status", label: String(localized: "Claude status"), value: claude, status: status(.serviceStatus)),
            SummaryRow(id: "route", label: String(localized: "Route"), value: route, status: status(.route)),
        ])

        return [exit, security, availability, leaks, consistency, more]
    }
}

// MARK: - Drawing

/// A value in a soft pill of the colour of its status, the way the reference sites show a result. No status is plain text.
struct StatusPill: View {
    let value: String
    let status: CheckStatus?
    var size: CGFloat = 10
    /// On the notch's black, the user's accent can be a dark colour that vanishes, so a note (not a pass or a problem) is plain white.
    var onBlack = false
    /// A value with no status still sits in a pill, a grey one, so every row of a card ends the same way.
    var neutralPill = false

    private func tint(_ status: CheckStatus) -> Color {
        onBlack && status == .info ? Color.white.opacity(0.9) : NetworkText.color(status)
    }

    var body: some View {
        if let status, status != .unavailable {
            Text(value)
                .font(.system(size: size, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, size * 0.7).padding(.vertical, size * 0.2)
                .background(Capsule().fill(tint(status).opacity(onBlack && status == .info ? 0.18 : 0.2)))
                .foregroundStyle(tint(status))
        } else if neutralPill {
            Text(value)
                .font(.system(size: size, weight: .semibold))
                .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
                .padding(.horizontal, size * 0.7).padding(.vertical, size * 0.2)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .foregroundStyle(Color.white.opacity(status == .unavailable ? 0.55 : 0.85))
        } else {
            Text(value)
                .font(.system(size: size, weight: .medium))
                .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
                .foregroundStyle(status == .unavailable ? Color.secondary : Color.primary)
        }
    }
}

struct SummaryCardView: View {
    enum Style { case notch, window }

    let card: SummaryCard
    var style: Style = .notch
    /// Rows to leave room for, so cards side by side in a grid come out the same height whatever each one has.
    var reservedRows: Int?

    private var isNotch: Bool { style == .notch }

    /// The window card's height for a number of rows: padding, title, and the rows with their gaps.
    private static func windowHeight(rows: Int) -> CGFloat {
        28 + 14 + 8 + CGFloat(rows) * 24 + CGFloat(max(rows - 1, 0)) * 8
    }
    private var size: CGFloat { isNotch ? 10 : 12 }

    var body: some View {
        VStack(alignment: .leading, spacing: isNotch ? 5 : 8) {
            HStack(spacing: 5) {
                Image(systemName: card.symbol)
                    .font(.system(size: isNotch ? 10 : 11, weight: .semibold))
                    // The notch is black: the user's accent can be a dark colour that vanishes on it, so the icon is plain white there.
                    .foregroundStyle(isNotch ? Color.white.opacity(0.85) : Color.effectiveAccent)
                Text(card.title)
                    .font(.system(size: isNotch ? 10 : 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !isNotch {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
            // In the notch the rows sit closer to each other than to the title, so the title reads as the card's heading
            // (8 + 2 × 3 is the 3 × 5 it replaces, minus one: the card keeps its height).
            VStack(alignment: .leading, spacing: isNotch ? 3 : 8) {
                ForEach(isNotch ? Array(card.rows.prefix(3)) : card.rows) { row in
                    HStack(spacing: 6) {
                        Text(verbatim: row.label)
                            .font(.system(size: size))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        StatusPill(value: row.value, status: row.status, size: size, onBlack: isNotch, neutralPill: isNotch)
                    }
                    .frame(height: isNotch ? 17 : 24)
                }
            }
            if isNotch { Spacer(minLength: 0) }
        }
        .padding(isNotch ? 8 : 14)
        .frame(maxWidth: .infinity, minHeight: isNotch ? nil : reservedRows.map(Self.windowHeight(rows:)), alignment: .topLeading)
    }
}
