#!/bin/bash
# UI tests one at a time, for an agentbox session. XCTest ends an app instance by signalling it from the Mac,
# which the box forbids: xcodebuild then never exits after the last test (and a second launch in one run fails with
# "Failed to terminate"). So each test is its own xcodebuild run; once its result is in the log, simctl ends the
# runner and removes the app, and xcodebuild is stopped.
# Builds the app first, so the tests always run on the current code. Runs inside an xcjob job, which boots the simulator:
#   xcjob run --kind ui --sim "Side iPhone 18 Pro" -- scripts/uitest-each.sh [TEST ...]   (default: every test)
#   … -- env SCREENSHOT_DIR=/abs/dir scripts/uitest-each.sh testScreenshots testLapScreenshots
#   … -- env CONFIG=Release scripts/uitest-each.sh NotificationTapTests      (a whole class, optimised build)
# A test can ask for what it can't do from the simulator, by a file in $HOST_DIR (see NotificationTapTests):
# "terminate" ends the app, "push" is sent to it as a notification. The file is removed once that is done.
# Logs: .build/ui/<test>.log. Prints PASS/FAIL per test; exit 1 if any failed.
set -uo pipefail
cd "$(dirname "$0")/.."
SIM=${XCJOB_SIM_UDID:?run this as an xcjob job with --sim}
APP=com.samuelshuster.timersmax
RUNNER=com.samuelshuster.timersmax.uitests.xctrunner
mkdir -p .build/ui
scripts/watch-build.sh phone || exit 1
tests_in() { sed -nE "s|^ *(@MainActor )?func (test[A-Za-z0-9]+)\(.*|$1/\2|p" "UITests/$1.swift"; }
[ $# -eq 0 ] && set -- TimersUITests NotificationTapTests
tests=()
for name in "$@"; do
  if [ -f "UITests/$name.swift" ]; then tests+=($(tests_in "$name"))
  elif [[ $name == */* ]]; then tests+=("$name")
  else tests+=("TimersUITests/$name"); fi
done
host=$PWD/.build/ui/host
rm -rf "$host"; mkdir -p "$host"
shots=${SCREENSHOT_DIR:-}
[ -n "$shots" ] && mkdir -p "$shots"
rc=0
xcrun simctl uninstall "$SIM" $APP 2>/dev/null
for t in "${tests[@]}"; do
  log=.build/ui/${t#*/}.log
  rm -f "$host"/*
  # The simulator remembers a refused alarm permission after the app is removed, and then never asks again.
  xcrun simctl privacy "$SIM" reset all $APP 2>/dev/null
  # xcodebuild installs the app only when a test launches it; these call an intent first, on a never opened app.
  case $t in
    SiriIntentTests/* | WidgetLinkTests/*)
      xcrun simctl install "$SIM" ".build/DerivedData/Build/Products/${CONFIG:-Debug}-iphonesimulator/Timers.app" \
        || { echo "FAIL $t"; echo "the app could not be installed"; rc=1; continue; } ;;
  esac
  TEST_RUNNER_SCREENSHOT_DIR=$shots TEST_RUNNER_TIMERS_SCREENSHOTS=${shots:+1} TEST_RUNNER_HOST_DIR=$host \
    xcodebuild -project Timers.xcodeproj -scheme Timers -destination "id=$SIM" -derivedDataPath .build/DerivedData \
    -configuration "${CONFIG:-Debug}" -testLanguage en -testRegion US "-only-testing:TimersUITests/$t" \
    test-without-building > "$log" 2>&1 &
  xb=$!
  for ((i = 0; i < 900; i++)); do
    kill -0 $xb 2>/dev/null || break
    grep -q "^Test Suite 'Selected tests' \(passed\|failed\)" "$log" && break
    [ -f "$host/terminate" ] && { xcrun simctl terminate "$SIM" $APP; rm -f "$host/terminate"; }
    [ -f "$host/push" ] && { xcrun simctl push "$SIM" $APP "$host/push"; rm -f "$host/push"; }
    sleep 1
  done
  xcrun simctl terminate "$SIM" $RUNNER 2>/dev/null
  for ((i = 0; i < 8; i++)); do kill -0 $xb 2>/dev/null || break; sleep 1; done
  kill $xb 2>/dev/null; wait $xb 2>/dev/null
  if grep -q "Test Case .* passed" "$log"; then echo "PASS $t"
  elif grep -q "Test Case .* skipped" "$log"; then echo "SKIP $t"
  else
    echo "FAIL $t"; grep -E "error:|failed \(" "$log" | cut -c1-300 | head -6; rc=1
  fi
  # Removed, not only ended: a launch can miss `-uitest` (the system may have started the app itself) and then uses
  # the store on disk, where the next test would find this one's running timers. xcodebuild installs it again.
  xcrun simctl uninstall "$SIM" $APP 2>/dev/null
done
exit $rc
