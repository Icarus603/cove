#!/bin/zsh
# Compiles RecordingWriter.swift with its checks and runs them: sounds keep their place in the file across gaps.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/recording_writer_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -suppress-warnings -o "$OUT/recording_writer_tests" boringNotch/modules/Recorder/RecorderModels.swift boringNotch/modules/Recorder/RecordingWriter.swift "$OUT/main.swift"
"$OUT/recording_writer_tests"
