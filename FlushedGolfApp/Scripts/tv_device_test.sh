#!/bin/zsh
# On-device test of Replays on a TV (Docs/LONG_TERM_PLAN_2026-11-18.md, stage 7).
#
# The owner's iPhone mirrors to the Apple TV while TVReplayDeviceTests (FlushedGolfUITests.swift)
# drives the app: the TV sheet, Film, a session, two saved swings handed over as if just recorded
# (the DEBUG "Fake swing" button), End session, close, mirroring off. Meanwhile this script takes
# an Apple TV screenshot every few seconds. Afterwards it fetches the app's TV trace (--tv-trace,
# `TVTrace` in TVDisplay.swift) and writes TestResults/tv/<time>/report.md: a phone and a TV
# picture for each step, the timings from "swing saved" to the replay on the TV, and the checks.
#
# Before a run:
#   - the iPhone unlocked on its stand, with Do Not Disturb on (screenshots catch notifications);
#   - the TV on and the Apple TV awake;
#   - Xcode signed in to the team's Apple ID (Settings › Accounts), then quit, so xcodebuild can
#     sign the test runner.
#
# Usage: FlushedGolfApp/Scripts/tv_device_test.sh [--manual] [--mirrored] [--no-build]
#   --manual    also wait for one real swing: stand at address for a few seconds (the plane line),
#               then swing. The test waits up to 4 minutes.
#   --mirrored  Screen Mirroring to the Apple TV is already on, started by hand: the test neither
#               starts nor stops it (for a phone whose Control Centre has no Screen Mirroring control)
#   --no-build  reuse the last build
# Environment: PHONE_UDID, TV_UDID, TV_NAME (the AirPlay name), TEAM, from Scripts/local.env.
set -uo pipefail
# This Mac's devices and signing come from Scripts/local.env (untracked), or the environment.
REPO_ROOT=$(cd "$(dirname "$0")" && git rev-parse --show-toplevel)
[[ -f "$REPO_ROOT/Scripts/local.env" ]] && source "$REPO_ROOT/Scripts/local.env"

PHONE=${PHONE_UDID:?set PHONE_UDID in Scripts/local.env}
TV=${TV_UDID:?set TV_UDID in Scripts/local.env}
TV_NAME=${TV_NAME:?set TV_NAME in Scripts/local.env}
TEAM=${TEAM:?set TEAM in Scripts/local.env}
MANUAL=0
MIRRORED=0
BUILD=1
for arg in "$@"; do
  case $arg in
    --manual) MANUAL=1 ;;
    --mirrored) MIRRORED=1 ;;
    --no-build) BUILD=0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

SCRIPTS=${0:A:h}
ROOT=${SCRIPTS:h:h}
PROJECT="$ROOT/FlushedGolfApp/FlushedGolf.xcodeproj"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/FlushedGolf-TVDeviceTest"
OUT="$ROOT/TestResults/tv/$(date +%Y-%m-%d_%H%M%S)"
mkdir -p "$OUT/tv"
[[ -f "$ROOT/TestResults/.gitignore" ]] || print '*' > "$ROOT/TestResults/.gitignore"

now() { perl -MTime::HiRes=time -e 'printf "%.3f", time' }
say() { print -- "[$(date +%H:%M:%S)] $*" }

# MARK: Checks before the run

say "Results: $OUT"
for attempt in {1..12}; do
  required=$(xcrun devicectl device info lockState --device "$PHONE" --json-output - 2>/dev/null \
    | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["passcodeRequired"])' 2>/dev/null)
  [[ $required == False ]] && break
  [[ $attempt == 1 ]] && say "Unlock the iPhone (waiting up to a minute)…"
  sleep 5
done
if [[ $required != False ]]; then
  say "The iPhone is locked or not reachable (lock state: ${required:-unknown})."; exit 1
fi

TV_SHOTS=1
for attempt in {1..18}; do
  displays=$(xcrun devicectl device info displays --device "$TV" 2>&1)
  if print -- "$displays" | grep -q "backlight is on"; then break; fi
  [[ $attempt == 1 ]] && say "Turn the TV on and wake the Apple TV with its remote (waiting up to 90 s)…"
  sleep 5
done
if ! print -- "$displays" | grep -q "Current Displays"; then
  say "The Apple TV can't be reached: running without TV screenshots."
  TV_SHOTS=0
elif ! print -- "$displays" | grep -q "backlight is on"; then
  # Starting AirPlay wakes it, so the screenshots start working once the test mirrors
  say "The Apple TV's screen is off; screenshots will start once mirroring wakes it."
elif ! xcrun devicectl device capture screenshot --device "$TV" --destination "$OUT/tv/probe.png" >/dev/null 2>&1; then
  say "An Apple TV screenshot failed now; trying again during the run."
fi

# MARK: Build

if [[ $BUILD == 1 ]]; then
  say "Building for the iPhone (log: build.log)…"
  if ! xcodebuild build-for-testing -project "$PROJECT" -scheme FlushedGolf \
      -destination "id=$PHONE" -derivedDataPath "$DERIVED" \
      -only-testing:FlushedGolfUITests/TVReplayDeviceTests \
      -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" > "$OUT/build.log" 2>&1; then
    grep -E "error:" "$OUT/build.log" | sort -u | head -10
    say "The build failed. If it says \"No Accounts\", sign Xcode in (Settings › Accounts) and quit it."
    exit 1
  fi
fi

# MARK: Apple TV screenshots, every few seconds while the test runs

tv_loop() {
  local n=0 start stop png jpg
  while [[ ! -f "$OUT/.stop" ]]; do
    n=$((n + 1))
    png=$(printf "%s/tv/tv_%04d.png" "$OUT" $n)
    jpg=${png:r}.jpg
    start=$(now)
    if xcrun devicectl device capture screenshot --device "$TV" --destination "$png" >/dev/null 2>&1; then
      stop=$(now)
      sips -s format jpeg -s formatOptions 75 -Z 1600 "$png" --out "$jpg" >/dev/null 2>&1 && rm -f "$png"
      print -- "$start\t$stop\ttv/${jpg:t}" >> "$OUT/tv/index.tsv"
    else
      print -- "$start\t$(now)\tfailed" >> "$OUT/tv/index.tsv"
      sleep 1
    fi
  done
}
rm -f "$OUT/tv/probe.png"
if [[ $TV_SHOTS == 1 ]]; then
  tv_loop &
  TV_LOOP=$!
fi

# MARK: The test

# Again just before the test: the waits and the build can be longer than the phone's Auto-Lock
required=$(xcrun devicectl device info lockState --device "$PHONE" --json-output - 2>/dev/null \
  | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["passcodeRequired"])' 2>/dev/null)
[[ $required != False ]] && say "Unlock the iPhone now: the test waits for it."
say "Running the test on the iPhone (log: test.log). Hands off the phone until it ends."
[[ $MANUAL == 1 ]] && say "After the second fake swing: stand at address for a few seconds, then hit one swing."
# xcodebuild hands TEST_RUNNER_* variables to the test, without the prefix
runner_env=(TEST_RUNNER_TV_TEST=1 "TEST_RUNNER_TV_NAME=$TV_NAME")
[[ $MANUAL == 1 ]] && runner_env+=(TEST_RUNNER_TV_TEST_MANUAL=1)
[[ $MIRRORED == 1 ]] && runner_env+=(TEST_RUNNER_TV_MIRRORED=1)
env "${runner_env[@]}" xcodebuild test-without-building -project "$PROJECT" -scheme FlushedGolf \
    -destination "id=$PHONE" -derivedDataPath "$DERIVED" \
    -only-testing:FlushedGolfUITests/TVReplayDeviceTests \
    -resultBundlePath "$OUT/result.xcresult" > "$OUT/test.log" 2>&1
TEST_STATUS=$?

touch "$OUT/.stop"
[[ -n ${TV_LOOP:-} ]] && wait $TV_LOOP
rm -f "$OUT/.stop"

# MARK: Results

xcrun devicectl device copy from --device "$PHONE" --domain-type appDataContainer \
  --domain-identifier com.flushedgolf.app --source Library/Caches/tv_trace.log \
  --destination "$OUT/tv_trace.log" >/dev/null 2>&1 || say "Could not fetch the app's TV trace."
if [[ -d "$OUT/result.xcresult" ]]; then
  xcrun xcresulttool export attachments --path "$OUT/result.xcresult" --output-path "$OUT/raw" >/dev/null 2>&1 \
    || say "Could not export the test's screenshots."
fi
python3 -I "$SCRIPTS/tv_test_report.py" "$OUT" "$TEST_STATUS"
rm -rf "$OUT/raw"
say "Report: $OUT/report.md"
exit $TEST_STATUS
