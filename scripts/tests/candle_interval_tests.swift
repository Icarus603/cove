import Foundation
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") { if !ok { failures += 1 }; print(ok ? "ok  " : "FAIL", name, detail) }

func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0, ms: Int = 0) -> Date {
    var c = DateComponents(); c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min; c.second = s
    return CandleInterval.utc.date(from: c)!.addingTimeInterval(Double(ms) / 1000)
}
let m = CandleInterval.mo1

// Binance spelling: "1M" is the month, "1m" would be the minute, and the other raw values are untouched.
check("raw value", m.rawValue == "1M" && CandleInterval(rawValue: "1M") == .mo1 && CandleInterval(rawValue: "1m") == nil)
check("order and count", CandleInterval.allCases.map(\.rawValue) == ["5m", "15m", "1h", "4h", "1d", "1w", "1M"])
check("fixed lengths unchanged", CandleInterval.allCases.dropLast().map(\.seconds) == [300, 900, 3600, 14_400, 86_400, 604_800])
check("only the month is calendar based", CandleInterval.allCases.filter(\.isCalendarMonth) == [.mo1])

// A fixed interval still closes after exactly its length.
let t = utc(2026, 3, 8, 1, 0)
check("fixed close", CandleInterval.h1.closeTime(forOpen: t) == t.addingTimeInterval(3600) && CandleInterval.w1.closeTime(forOpen: t) == t.addingTimeInterval(604_800))

// Month ends: the real next opening, whatever the month's length. Candle ranges verified against Binance's own openTime/closeTime.
check("31-day month", m.closeTime(forOpen: utc(2026, 12, 1)) == utc(2027, 1, 1))
check("30-day month", m.closeTime(forOpen: utc(2026, 11, 1)) == utc(2026, 12, 1))
check("28-day February", m.closeTime(forOpen: utc(2026, 2, 1)) == utc(2026, 3, 1))
check("29-day February (leap)", m.closeTime(forOpen: utc(2024, 2, 1)) == utc(2024, 3, 1))
check("year rollover", m.closeTime(forOpen: utc(2026, 12, 1)).timeIntervalSince(utc(2026, 12, 1)) == 31 * 86_400)

// The reason closeTime exists: a trade in the last second of a 31-day month belongs to it, the next instant does not.
let open = utc(2026, 12, 1), close = m.closeTime(forOpen: open)
let lastTrade = utc(2026, 12, 31, 23, 59, 59, ms: 999)
check("last millisecond is inside", lastTrade >= open && lastTrade < close)
check("first millisecond of next month is outside", !(utc(2027, 1, 1) < close))
check("nominal 30 days would have lost it", !(lastTrade < open.addingTimeInterval(m.seconds)))

// Axis strides and where labels land.
check("stride picks wider steps for narrower candles", MonthAxis.stride(step: 56) == 1 && MonthAxis.stride(step: 20) == 3
      && MonthAxis.stride(step: 10) == 6 && MonthAxis.stride(step: 4) == 24 && MonthAxis.stride(step: 0) == 120)
func ticks(_ stride: Int, from: (Int, Int), months: Int) -> [String] {
    (0..<months).compactMap { i in
        let total = from.0 * 12 + from.1 - 1 + i
        let d = utc(total / 12, total % 12 + 1, 1)
        return MonthAxis.isTick(open: d, stride: stride) ? "\(total / 12)-\(total % 12 + 1)" : nil
    }
}
check("stride 1 labels every month", ticks(1, from: (2026, 1), months: 4) == ["2026-1", "2026-2", "2026-3", "2026-4"])
check("stride 3 is quarters", ticks(3, from: (2025, 11), months: 15) == ["2026-1", "2026-4", "2026-7", "2026-10", "2027-1"])
check("stride 6 is Jan and Jul", ticks(6, from: (2025, 11), months: 9) == ["2026-1", "2026-7"])
check("stride 12 is January", ticks(12, from: (2025, 6), months: 40) == ["2026-1", "2027-1", "2028-1"])
check("stride 24 is January of even years", ticks(24, from: (2025, 6), months: 60) == ["2026-1", "2028-1", "2030-1"])
check("january gets the year", MonthAxis.isYearLabel(open: utc(2027, 1, 1)) && !MonthAxis.isYearLabel(open: utc(2027, 2, 1)))

// Time zone independence: a month opens at 00:00 UTC, which is still the month before in the Americas.
let west = Calendar(identifier: .gregorian)
var westCal = west; westCal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
check("local calendar would misplace the month", westCal.component(.month, from: utc(2026, 12, 1)) == 11)
check("tick and year label ignore the local zone", MonthAxis.isTick(open: utc(2027, 1, 1), stride: 12) && MonthAxis.isYearLabel(open: utc(2027, 1, 1)))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
