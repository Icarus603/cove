#!/bin/zsh
# Compiles ScreenshotLocation.swift with its checks and runs them: where screenshots are saved and when one counts as new.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/screenshot_location_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/screenshot_location_tests" boringNotch/modules/ScreenshotLocation.swift "$OUT/main.swift"
"$OUT/screenshot_location_tests"
