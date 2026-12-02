#!/bin/zsh
# Compiles CandleInterval.swift with its checks and runs them twice, in UTC and in a zone west of Greenwich, to prove the
# monthly candle's boundaries and labels do not depend on the Mac's time zone.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/candle_interval_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/candle_interval_tests" boringNotch/modules/Markets/CandleInterval.swift "$OUT/main.swift"
TZ=UTC "$OUT/candle_interval_tests"
TZ=America/Los_Angeles "$OUT/candle_interval_tests"
TZ=Asia/Hong_Kong "$OUT/candle_interval_tests"
