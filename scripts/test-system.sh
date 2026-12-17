#!/bin/zsh
# Compiles the System tab's arithmetic and reader (modules/System/SystemMetrics.swift, SystemReader.swift) with their checks and runs
# them: CPU, memory and power sums against worked examples, counter wrap-around, the text, and a live reading of this Mac.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/system_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/system_tests" boringNotch/modules/System/SystemMetrics.swift boringNotch/modules/System/SystemReader.swift "$OUT/main.swift"
"$OUT/system_tests"
