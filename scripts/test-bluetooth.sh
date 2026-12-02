#!/bin/zsh
# Compiles the Bluetooth tab's parser (modules/Devices/BluetoothDevices.swift) with its checks and runs them: the made-up sample
# in the style of system_profiler, odd battery readings, kinds, an off controller, bad input, and this Mac's real output.
set -euo pipefail
cd "${0:A:h}/.."
OUT="$(mktemp -d)"
cp scripts/tests/bluetooth_tests.swift "$OUT/main.swift"   # top-level code has to live in main.swift
swiftc -O -o "$OUT/bluetooth_tests" boringNotch/modules/Devices/BluetoothDevices.swift "$OUT/main.swift"
"$OUT/bluetooth_tests"
