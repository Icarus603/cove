import Foundation

/// Display helpers for the Network tab that do not depend on the interface.
public enum NetCheckFormat {
    /// `180.176.224.30` → `180.176.*.*`, `2400:cb00:1484:1024::6817:6198` → `2400:cb00:*`. A shared screen or a screenshot should not
    /// carry the whole address.
    public static func maskedAddress(_ address: String) -> String {
        if address.contains(":") {
            let groups = address.split(separator: ":", omittingEmptySubsequences: true).prefix(2)
            return groups.isEmpty ? "*" : groups.joined(separator: ":") + ":*"
        }
        let parts = address.split(separator: ".")
        guard parts.count == 4 else { return address }
        return parts.prefix(2).joined(separator: ".") + ".*.*"
    }

    /// The flag emoji for an ISO 3166-1 alpha-2 code, or an empty string for anything else.
    public static func flag(_ countryCode: String?) -> String {
        guard let code = countryCode?.uppercased(), code.count == 2, code.unicodeScalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 })
        else { return "" }
        return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) }))
    }
}
