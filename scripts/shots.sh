#!/bin/zsh
# Builds Cove (Debug), runs it once and takes real screen captures: the closed notch and each settings tab.
# Unlike the off-screen snapshots these show the sidebar and the notch exactly as on screen. Needs the
# terminal app to have Screen Recording access. The installed Cove should be left alone: this is a separate run.
#
#   scripts/shots.sh                       # every tab -> build/shots
#   scripts/shots.sh Modules,Advanced      # only these tabs
#   OUT=/some/dir scripts/shots.sh
set -euo pipefail
cd "${0:A:h}/.."
OUT="${OUT:-$PWD/build/shots}"
rm -rf "$OUT"; mkdir -p "$OUT"
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -derivedDataPath .build/xcode \
  build CODE_SIGNING_ALLOWED=NO 2>&1 | grep -E "error: |\*\* BUILD" || true
env COVE_SHOT_DIR="$OUT" ${COVE_SHOT_NOTCH_TAB:+COVE_SHOT_NOTCH_TAB=$COVE_SHOT_NOTCH_TAB} ${COVE_SHOT_SCENARIO:+COVE_SHOT_SCENARIO=$COVE_SHOT_SCENARIO} ${COVE_SHOT_NETWORK_WINDOW:+COVE_SHOT_NETWORK_WINDOW=$COVE_SHOT_NETWORK_WINDOW} ${COVE_SHOT_MARKET_DETAIL:+COVE_SHOT_MARKET_DETAIL=$COVE_SHOT_MARKET_DETAIL} ${COVE_SHOT_CHART_STEPS:+COVE_SHOT_CHART_STEPS=$COVE_SHOT_CHART_STEPS} ${COVE_SHOT_SAMPLE:+COVE_SHOT_SAMPLE=$COVE_SHOT_SAMPLE} ${COVE_SHOT_MARKETS_QUERY:+COVE_SHOT_MARKETS_QUERY=$COVE_SHOT_MARKETS_QUERY} ${COVE_SHOT_MARKETS_LOGIC:+COVE_SHOT_MARKETS_LOGIC=$COVE_SHOT_MARKETS_LOGIC} ${COVE_SHOT_WINDOW_SIZE:+COVE_SHOT_WINDOW_SIZE=$COVE_SHOT_WINDOW_SIZE} ${COVE_SHOT_PLAYER_LOGIC:+COVE_SHOT_PLAYER_LOGIC=$COVE_SHOT_PLAYER_LOGIC} ${COVE_SHOT_PLAYER_ENGINE:+COVE_SHOT_PLAYER_ENGINE=$COVE_SHOT_PLAYER_ENGINE} ${COVE_SHOT_PLAYER_UI:+COVE_SHOT_PLAYER_UI=$COVE_SHOT_PLAYER_UI} ${COVE_SHOT_PLAYER_TYPING:+COVE_SHOT_PLAYER_TYPING=$COVE_SHOT_PLAYER_TYPING} COVE_PLAYER_SANDBOX="$(mktemp -d)" ${1:+COVE_SHOT_TABS=$1} .build/xcode/Build/Products/Debug/Cove.app/Contents/MacOS/Cove >/dev/null 2>&1 &
PID=$!
for _ in {1..90}; do [[ -f "$OUT/DONE" ]] && break; sleep 1; done
kill $PID 2>/dev/null || true
pkill -f "Build/Products/Debug/Cove.app" 2>/dev/null || true
ls "$OUT"
