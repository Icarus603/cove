import Foundation

/// Where Claude says it can be used, as ISO 3166-1 alpha-2 codes. Copied from Anthropic's own page on 2026-11-29:
/// https://www.anthropic.com/supported-countries (Claude.ai, the API and Claude Code share one list).
/// Anthropic treats any place that is not listed as unsupported, and changes the list now and then, so a miss here is a strong
/// hint rather than a verdict: the API probe in `NetCheckEvaluator` is what actually confirms a block.
public enum SupportedRegions {
    /// The day the list below was copied.
    public static let copiedOn = "2026-11-29"
    public static let sourceURL = "https://www.anthropic.com/supported-countries"

    public static func supports(countryCode: String) -> Bool {
        claude.contains(countryCode.uppercased())
    }

    public static let claude: Set<String> = Set("""
        AD AE AG AL AM AO AR AT AU AZ BA BB BD BE BF BG BH BI BJ BN BO BR BS BT BW BZ CA CD CF CG CH CI CL
        CM CO CR CV CY CZ DE DJ DK DM DO DZ EC EE EG ER ES ET FI FJ FM FR GA GB GD GE GH GM GN GQ GR GT GW
        GY HN HR HT HU ID IE IL IN IQ IS IT JM JO JP KE KG KH KI KM KN KR KW KZ LA LB LC LI LK LR LS LT LU
        LV LY MA MC MD ME MG MH MK ML MN MR MT MU MV MW MX MY MZ NA NE NG NI NL NO NP NR NZ OM PA PE PG PH
        PK PL PS PT PW PY QA RO RS RW SA SB SC SD SE SG SI SK SL SM SN SO SR SS ST SV SZ TD TG TH TJ TL TM
        TN TO TR TT TV TW TZ UA UG US UY UZ VA VC VN VU WS ZA ZM ZW
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
}
