//
//  CandleInterval.swift
//  boringNotch
//
//  The candle lengths the detail chart offers, and the calendar arithmetic the monthly one needs. Foundation only, so
//  scripts/test-candle-interval.sh can compile it on its own.
//

import Foundation

enum CandleInterval: String, CaseIterable, Identifiable {
    /// `1M` is Binance's own spelling and is case-sensitive: `1m` is the minute.
    case m5 = "5m", m15 = "15m", h1 = "1h", h4 = "4h", d1 = "1d", w1 = "1w", mo1 = "1M"
    var id: String { rawValue }

    /// Length in seconds. For the monthly candle this is a nominal 30 days, good for spacing labels; where the real end of a
    /// candle matters (does a trade belong to it?) use `closeTime(forOpen:)`.
    var seconds: TimeInterval {
        switch self {
        case .m5: return 300
        case .m15: return 900
        case .h1: return 3600
        case .h4: return 14_400
        case .d1: return 86_400
        case .w1: return 604_800
        case .mo1: return 2_592_000
        }
    }

    var isCalendarMonth: Bool { self == .mo1 }

    /// Binance opens a monthly candle at 00:00 UTC on the 1st, whatever the user's time zone is.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// The instant the candle that opened at `open` ends (exclusive): the opening of the next one.
    func closeTime(forOpen open: Date) -> Date {
        guard isCalendarMonth else { return open.addingTimeInterval(seconds) }
        return Self.utc.date(byAdding: .month, value: 1, to: open) ?? open.addingTimeInterval(seconds)
    }
}

/// Axis labels for monthly candles. Months are not a fixed number of seconds, so the time axis cannot use the
/// "block of N seconds since 1970" rule the shorter intervals use.
enum MonthAxis {
    /// Months between two labels, so that they sit about `spacing` points apart when a candle is `step` points wide.
    static func stride(step: Double, spacing: Double = 56) -> Int {
        let wanted = spacing / max(step, 0.001)
        return [1, 2, 3, 6, 12, 24, 60].first { Double($0) >= wanted } ?? 120
    }

    /// Whether a label goes at the candle opening at `open`. Counted from year 0, so a 3-month stride always lands on
    /// January, April, July and October, and a 12-month one on January.
    static func isTick(open: Date, stride: Int) -> Bool {
        let c = CandleInterval.utc.dateComponents([.year, .month], from: open)
        guard let year = c.year, let month = c.month, stride > 0 else { return false }
        return (year * 12 + month - 1) % stride == 0
    }

    /// January labels carry the year, the others the month.
    static func isYearLabel(open: Date) -> Bool {
        CandleInterval.utc.component(.month, from: open) == 1
    }
}
