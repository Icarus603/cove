#!/bin/zsh
# Compiles ViewerFiles.swift with its checks and runs them.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/viewer_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/viewer_tests" boringNotch/modules/Viewer/ViewerFiles.swift "$OUT/main.swift"
"$OUT/viewer_tests"
