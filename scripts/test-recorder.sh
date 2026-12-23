#!/bin/zsh
# Compiles the recorder's rules (modules/Recorder/RecorderModels.swift) with their checks and runs them: the clock that cuts pauses
# out, which file is written for which formats, the choice of microphone, sizes, bit rates and names. Records nothing.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/recorder_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/recorder_tests" boringNotch/modules/Recorder/RecorderModels.swift "$OUT/main.swift"
"$OUT/recorder_tests"
