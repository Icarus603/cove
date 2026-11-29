//
//  NetworkReportText.swift
//  boringNotch
//
//  The plain-text report the window's "Copy report" puts on the pasteboard: the verdict, the exit address and every check with its
//  result, in the language of the interface. The address is masked unless the user chose to show it.
//

import Foundation
import NotchKit

enum NetworkReportText {
    static func make(snapshot: NetSnapshot, report: NetReport, reveal: Bool) -> String {
        var lines: [String] = []
        lines.append("Cove · " + String(localized: "Network Check") + " · Claude")
        lines.append(snapshot.date.formatted(date: .abbreviated, time: .standard))
        lines.append("")
        lines.append(String(localized: "Verdict") + ": " + NetworkText.verdict(report.verdict) + " — " + NetworkText.verdictSentence(report.verdict))
        if let ip = snapshot.ip {
            let address = reveal ? ip : NetCheckFormat.maskedAddress(ip)
            let place = snapshot.geo.first(where: { $0.countryCode != nil })?.placeName ?? ""
            let network = [snapshot.profile?.asn, snapshot.profile?.organization].compactMap { $0 }.joined(separator: " ")
            lines.append(String(localized: "Exit") + ": " + [address, place, network].filter { !$0.isEmpty }.joined(separator: " · "))
        }
        for category in CheckCategory.allCases {
            lines.append("")
            lines.append("# " + NetworkText.category(category))
            for result in report.results(in: category) {
                lines.append("[\(NetworkText.status(result.status))] \(NetworkText.title(result.id)) — \(NetworkText.result(result.kind))")
            }
        }
        lines.append("")
        lines.append(String(localized: "This is what Cove sees. A browser with its own proxy may see something else."))
        return lines.joined(separator: "\n")
    }
}
