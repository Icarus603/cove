#!/bin/zsh
# Compiles TextRecognizer.swift with its checks and runs them.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/shelf_text_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/shelf_text_tests" boringNotch/modules/Shelf/TextRecognizer.swift "$OUT/main.swift"
"$OUT/shelf_text_tests" "$@"
