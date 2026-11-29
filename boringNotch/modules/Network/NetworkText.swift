//
//  NetworkText.swift
//  boringNotch
//
//  The words for what NotchKit's NetCheck decided. The checks name what they found by kind; this is where each check gets its title,
//  what it does, why it matters, what to do about it, and where each result gets its sentence.
//

import Foundation
import NotchKit
import SwiftUI

enum NetworkText {
    // MARK: Words for the verdict and the statuses

    static func verdict(_ verdict: Verdict) -> String {
        switch verdict {
        case .suitable: return String(localized: "Suitable")
        case .risky: return String(localized: "Risky")
        case .unsuitable: return String(localized: "Not suitable")
        case .unknown: return String(localized: "Unknown")
        }
    }

    static func verdictSentence(_ verdict: Verdict) -> String {
        switch verdict {
        case .suitable: return String(localized: "This connection looks good for Claude.")
        case .risky: return String(localized: "Claude should work, but something here can cause trouble.")
        case .unsuitable: return String(localized: "Claude will not work well on this connection.")
        case .unknown: return String(localized: "Not enough came back to say.")
        }
    }

    static func status(_ status: CheckStatus) -> String {
        switch status {
        case .pass: return String(localized: "Passed")
        case .info: return String(localized: "Notice")
        case .warning: return String(localized: "Warning")
        case .failure: return String(localized: "Problem")
        case .unavailable: return String(localized: "Not checked")
        }
    }

    // MARK: Countries and numbers

    /// "Taiwan" for `TW`, in the language of the interface.
    static func country(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    /// "🇹🇼 Taiwan".
    static func flaggedCountry(_ code: String) -> String {
        let flag = NetCheckFormat.flag(code)
        return flag.isEmpty ? country(code) : "\(flag) \(country(code))"
    }

    static func milliseconds(_ value: Int?) -> String {
        value.map { "\($0) ms" } ?? "—"
    }

    // MARK: Categories

    static func category(_ category: CheckCategory) -> String {
        switch category {
        case .access: return String(localized: "Access")
        case .connection: return String(localized: "Connection")
        case .address: return String(localized: "Address")
        case .leaks: return String(localized: "Leaks")
        case .route: return String(localized: "Route")
        case .reputation: return String(localized: "Reputation")
        case .status: return String(localized: "Service status")
        }
    }

    static func categorySubtitle(_ category: CheckCategory) -> String {
        switch category {
        case .access: return String(localized: "Whether Claude lets this connection in.")
        case .connection: return String(localized: "How fast and how steadily the Claude hosts answer.")
        case .address: return String(localized: "What the exit address is and how it looks.")
        case .leaks: return String(localized: "Whether DNS, IPv6 and UDP leave the same way as web traffic.")
        case .route: return String(localized: "How this Mac sends its traffic out.")
        case .reputation: return String(localized: "Whether the address is on public blocklists.")
        case .status: return String(localized: "Whether Anthropic reports problems.")
        }
    }

    static func symbol(_ category: CheckCategory) -> String {
        switch category {
        case .access: return "lock.open"
        case .connection: return "bolt.horizontal"
        case .address: return "mappin.and.ellipse"
        case .leaks: return "drop"
        case .route: return "arrow.triangle.branch"
        case .reputation: return "shield.lefthalf.filled"
        case .status: return "waveform.path.ecg"
        }
    }

    // MARK: One check

    static func title(_ id: CheckID) -> String {
        switch id {
        case .region: return String(localized: "Region")
        case .apiAccess: return String(localized: "API access")
        case .egressConsistency: return String(localized: "Same exit for web and API")
        case .endpointApp: return EndpointRole.app.host
        case .endpointAPI: return EndpointRole.api.host
        case .endpointConsole: return EndpointRole.console.host
        case .addressType: return String(localized: "Address type")
        case .proxyFlags: return String(localized: "Proxy, Tor and WARP")
        case .geoAgreement: return String(localized: "Location sources")
        case .timezone: return String(localized: "Time zone")
        case .dns: return String(localized: "DNS resolver")
        case .ipv6: return String(localized: "IPv6")
        case .udp: return String(localized: "UDP (STUN)")
        case .route: return String(localized: "Route")
        case .blocklists: return String(localized: "Blocklists")
        case .serviceStatus: return String(localized: "Claude service status")
        }
    }

    /// What the check does.
    static func what(_ id: CheckID) -> String {
        switch id {
        case .region: return String(localized: "Whether the country your connection exits from is on Anthropic's list of supported countries.")
        case .apiAccess: return String(localized: "Asks api.anthropic.com for its model list without a key. The normal answer is 401; a refused region gets 403 “Request not allowed”.")
        case .egressConsistency: return String(localized: "Compares the address claude.ai and api.anthropic.com see. Split routing can send the browser and Claude Code out of different places.")
        case .endpointApp, .endpointAPI, .endpointConsole: return String(localized: "Asks the host several times, each on a fresh connection, and times the lookup, the handshakes and the first byte.")
        case .addressType: return String(localized: "Whether the exit address belongs to a home or mobile network, or to a data centre.")
        case .proxyFlags: return String(localized: "Whether lookup databases list the address as a proxy or a Tor exit, and whether Cloudflare WARP is on.")
        case .geoAgreement: return String(localized: "Asks several lookup services where the address is and compares their answers.")
        case .timezone: return String(localized: "Compares this Mac's time zone with the one the address implies.")
        case .dns: return String(localized: "Finds which DNS resolver the system really uses and where it is.")
        case .ipv6: return String(localized: "Checks whether this Mac has IPv6 and, if so, where it exits.")
        case .udp: return String(localized: "Asks a STUN server which address it sees on UDP traffic, which a TCP-only proxy would not cover.")
        case .route: return String(localized: "Reads how this Mac sends traffic out: system proxies, tunnels and the default route.")
        case .blocklists: return String(localized: "Looks the address up in public spam and abuse blocklists over DNS.")
        case .serviceStatus: return String(localized: "Reads status.claude.com for incidents that would make Claude slow or unavailable for everyone.")
        }
    }

    /// Why it matters for Claude.
    static func why(_ id: CheckID) -> String {
        switch id {
        case .region: return String(localized: "Anthropic only serves the countries on its list. From anywhere else, sign-in and requests can be refused.")
        case .apiAccess: return String(localized: "This is the clearest sign of whether Anthropic accepts your region, and it is the host Claude Code and the SDKs use.")
        case .egressConsistency: return String(localized: "If the two exit in different countries or networks, one can work while the other is refused.")
        case .endpointApp, .endpointAPI, .endpointConsole: return String(localized: "Slow or dropped connections make chats stall and Claude Code time out.")
        case .addressType: return String(localized: "Data-centre addresses are shared with a lot of automated traffic, so they are looked at more closely.")
        case .proxyFlags: return String(localized: "Addresses known as proxies are shared and often abused, so they are more likely to be limited.")
        case .geoAgreement: return String(localized: "When sources disagree, the address is probably new or has moved, and its location may be misjudged.")
        case .timezone: return String(localized: "A time zone far from where the address is can be a signal an account is questioned on.")
        case .dns: return String(localized: "A resolver in another country shows your lookups do not follow the same path as your traffic.")
        case .ipv6: return String(localized: "An IPv6 address that exits somewhere else can reveal a different location than the one you set.")
        case .udp: return String(localized: "UDP that leaves by another route shows the real address even when TCP goes through a proxy.")
        case .route: return String(localized: "Cove sees the system's route. A browser with its own proxy can exit somewhere else, so this explains differences.")
        case .blocklists: return String(localized: "Many services treat addresses on blocklists as higher risk.")
        case .serviceStatus: return String(localized: "An outage on Anthropic's side looks like a network problem, but nothing you change will fix it.")
        }
    }

    /// What to do when the check warns or fails. Checks that cannot go wrong have none.
    static func advice(_ id: CheckID) -> String? {
        switch id {
        case .region: return String(localized: "Switch your proxy or VPN to an exit in a supported country.")
        case .apiAccess: return String(localized: "Change the exit or the network and check again. If the exit is in a supported country, the address itself may be restricted.")
        case .egressConsistency: return String(localized: "Make your rules send claude.ai and api.anthropic.com through the same node.")
        case .endpointApp, .endpointAPI, .endpointConsole: return String(localized: "Try another node or network. A closer exit, a wired connection or 5 GHz Wi-Fi usually helps.")
        case .addressType: return String(localized: "Use a residential or mobile exit if you can. Shared data-centre addresses are the most likely to be limited.")
        case .proxyFlags: return String(localized: "Use a dedicated or residential exit instead of a shared proxy address.")
        case .geoAgreement: return String(localized: "Often harmless if Claude accepts you. Another node may be located more consistently.")
        case .timezone: return String(localized: "Set this Mac's time zone to match the exit's location, or choose an exit near where you really are.")
        case .dns: return String(localized: "Send DNS through the proxy as well (remote DNS), or use a resolver in the same country as the exit.")
        case .ipv6: return String(localized: "Turn IPv6 off for the network service, or make the proxy carry IPv6 too.")
        case .udp: return String(localized: "Make the proxy carry UDP, or turn on TUN mode so all traffic is covered.")
        case .blocklists: return String(localized: "Ask your provider for another address, or use a different exit.")
        case .serviceStatus: return String(localized: "Wait for Anthropic to resolve it, and follow status.claude.com.")
        case .route: return nil
        }
    }

    // MARK: Results

    static func result(_ kind: ResultKind) -> String {
        switch kind {
        case .unknown:
            return String(localized: "Could not be checked.")
        case .regionSupported(let code):
            return String(localized: "Exiting in \(country(code)), which is on Anthropic's list.")
        case .regionUnsupported(let code):
            return String(localized: "Exiting in \(country(code)), which is not on Anthropic's list.")
        case .apiAccepted(let status):
            return String(localized: "api.anthropic.com accepts the region (HTTP \(status) without a key).")
        case .apiRefusedRegion:
            return String(localized: "api.anthropic.com refuses requests from this region.")
        case .apiChallenged:
            return String(localized: "Cloudflare put a check page in front of the API.")
        case .apiUnreachable:
            return String(localized: "api.anthropic.com cannot be reached.")
        case .egressSame:
            return String(localized: "Both hosts see the same address.")
        case .egressSplit:
            return String(localized: "The web and the API exit from different addresses.")
        case .endpointFast(let ms):
            return String(localized: "Answers in a median of \(ms) ms.")
        case .endpointChallenged(let ms):
            return String(localized: "Answers in a median of \(ms) ms, behind Cloudflare's check page.")
        case .endpointSlow(let ms):
            return String(localized: "Slow: a median of \(ms) ms.")
        case .endpointUnsteady(let ms):
            return String(localized: "Unsteady: the slowest answer took \(ms) ms longer than the fastest.")
        case .endpointPartial(let failed, let total):
            return String(localized: "\(failed) of \(total) requests failed.")
        case .endpointDown:
            return String(localized: "Cannot be reached.")
        case .addressResidential:
            return String(localized: "A home or business network, not a data centre.")
        case .addressMobile:
            return String(localized: "A mobile network.")
        case .addressHosting:
            return String(localized: "Belongs to a hosting provider (data centre).")
        case .proxyNone:
            return String(localized: "Not listed as a proxy or a Tor exit.")
        case .proxyListed:
            return String(localized: "Listed as a proxy.")
        case .torExit:
            return String(localized: "A Tor exit node.")
        case .warpOn:
            return String(localized: "Cloudflare WARP is on.")
        case .geoAgree(let sources, let code):
            return String(localized: "\(sources) sources agree on \(country(code)).")
        case .geoDisagree(let codes):
            return String(localized: "Sources disagree: \(codes.map(country).joined(separator: ", ")).")
        case .timezoneMatch(let zone):
            return String(localized: "Matches the address (\(zone)).")
        case .timezoneMismatch(let system, let address):
            return String(localized: "This Mac is on \(system), the address is on \(address).")
        case .dnsMatch(let code):
            return String(localized: "DNS resolves through \(country(code)), the same country.")
        case .dnsMismatch(let resolver, let address):
            return String(localized: "DNS goes through \(country(resolver)), but the address is in \(country(address)).")
        case .ipv6None:
            return String(localized: "No IPv6 route, so nothing can leak.")
        case .ipv6Match(let code):
            return String(localized: "IPv6 exits in \(country(code)), the same country.")
        case .ipv6Mismatch(let ipv6, let address):
            return String(localized: "IPv6 exits in \(country(ipv6)), but IPv4 exits in \(country(address)).")
        case .udpSame:
            return String(localized: "UDP exits through the same address.")
        case .udpDifferent:
            return String(localized: "UDP leaves through a different address than web traffic.")
        case .routeDirect:
            return String(localized: "Your traffic goes out directly from this Mac, with no proxy or tunnel.")
        case .routeSystemProxy:
            return String(localized: "Your traffic goes through the system proxy, so Claude sees the proxy's exit address.")
        case .routeFakeIP:
            return String(localized: "A proxy takes over your connections, so Claude sees the proxy's exit address.")
        case .routeTunnel:
            return String(localized: "A VPN or tunnel carries your traffic, so Claude sees its exit address.")
        case .blocklistsClean(let total):
            return String(localized: "Not listed on any of \(total) blocklists.")
        case .blocklistsListed(let listed, let total):
            return String(localized: "Listed on \(listed) of \(total) blocklists.")
        case .statusOperational:
            return String(localized: "All systems operational.")
        case .statusDegraded(let description), .statusMajor(let description):
            return String(localized: "Anthropic reports: \(description)")
        }
    }

    // MARK: Colours

    static func color(_ status: CheckStatus) -> Color {
        switch status {
        case .pass: return .green
        case .info: return Color.effectiveAccent
        case .warning: return Color.coveWarning
        case .failure: return .red
        case .unavailable: return .gray
        }
    }

    static func symbol(_ status: CheckStatus) -> String {
        switch status {
        case .pass: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        case .unavailable: return "minus.circle"
        }
    }

    static func color(_ verdict: Verdict) -> Color {
        switch verdict {
        case .suitable: return .green
        case .risky: return Color.coveWarning
        case .unsuitable: return .red
        case .unknown: return .gray
        }
    }

    static func symbol(_ verdict: Verdict) -> String {
        switch verdict {
        case .suitable: return "checkmark.circle.fill"
        case .risky: return "exclamationmark.triangle.fill"
        case .unsuitable: return "xmark.octagon.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }
}
