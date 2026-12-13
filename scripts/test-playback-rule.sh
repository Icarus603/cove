#!/bin/zsh
# Compiles PlaybackRule.swift with its checks and runs them.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/playback_rule_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/playback_rule_tests" boringNotch/modules/PlaybackRule.swift "$OUT/main.swift"
"$OUT/playback_rule_tests"
