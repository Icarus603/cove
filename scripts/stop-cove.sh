#!/bin/zsh
# Stops Cove completely: every process running from inside a Cove.app (the app, its XPC helper, Sparkle's services), every
# child of those, and the media adapter (/usr/bin/perl running Cove's mediaremote-adapter.pl), which outlives a killed app as an
# orphan. Each app is first asked to quit as if from its menu, so it runs its quit work (the screenshot settings it changed are
# put back); the app and its XPC helper ignore SIGTERM. Whatever is still there after that is forced, then /bin/ps is checked
# and the script fails if anything is left.
#
#   scripts/stop-cove.sh            # every Cove, installed or built here
#   scripts/stop-cove.sh Debug      # only those whose path contains "Debug/Cove.app"
#
# Processes are matched on their executable path, not on their command line, so a shell that only mentions Cove is never hit.
set -uo pipefail
SCOPE="${1:+$1/}Cove.app/Contents/"

cove_pids() {
  local pid ppid exe args
  # comm is the executable's full path; args is only read for perl, to find the adapter by its script.
  /bin/ps -axo pid=,ppid=,comm= | while read -r pid ppid exe; do
    if [[ "$exe" == *"$SCOPE"* ]]; then print "$pid"
    elif [[ "$exe" == /usr/bin/perl ]]; then
      args=$(/bin/ps -o args= -p "$pid" 2>/dev/null)
      [[ "$args" == *"${SCOPE}Resources/mediaremote-adapter.pl"* ]] && print "$pid"
    fi
  done | while read -r pid; do
    print "$pid"
    /usr/bin/pgrep -P "$pid"   # anything else the app started
  done | sort -un
}

# 1. Ask every running Cove.app to quit, by its bundle path (the installed and the Debug app share one bundle id).
asked=0
for exe in ${(f)"$(/bin/ps -axo comm= | grep -F "${SCOPE}MacOS/Cove" | sort -u)"}; do
  asked=1
  /usr/bin/osascript -e "with timeout of 5 seconds" -e "tell application \"${exe%/Contents/MacOS/Cove}\" to quit" -e "end timeout" >/dev/null 2>&1
done
gone() { PIDS=($(cove_pids)); (( ${#PIDS} == 0 )); }
gone && exit 0
(( asked )) && for _ in {1..50}; do gone && exit 0; sleep 0.1; done   # only an app that was asked gets time

# 2. Then the rest, by signal: TERM for what listens to it (the adapter), KILL for what is still there two seconds later.
kill -TERM "${PIDS[@]}" 2>/dev/null
for _ in {1..20}; do gone && exit 0; sleep 0.1; done
kill -KILL "${PIDS[@]}" 2>/dev/null
sleep 0.5
if ! gone; then
  echo "Cove is still running:" >&2
  /bin/ps -o pid=,command= -p "${(j:,:)PIDS}" >&2
  exit 1
fi
