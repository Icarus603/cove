#!/bin/zsh
# Compiles RemovedAgentsCleanup.swift with its checks and runs them: what it takes out of other tools' configs.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/agent_cleanup_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/agent_cleanup_tests" boringNotch/modules/RemovedAgentsCleanup.swift "$OUT/main.swift"
"$OUT/agent_cleanup_tests"
