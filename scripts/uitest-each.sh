#!/bin/bash
# UI tests one at a time, for an agentbox session. XCTest ends an app instance by signalling it from the Mac,
# which the box forbids: xcodebuild then never exits after the last test (and a second launch in one run fails with
# "Failed to terminate"). So each test is its own xcodebuild run; once its result is in the log, simctl ends the
# runner and removes the app, and xcodebuild is stopped.
# Runs inside an xcjob job, which boots the simulator; needs `build-for-testing` first (same DerivedData):
#   xcjob run --kind ui --sim "Side iPhone 18 Pro" -- scripts/uitest-each.sh [TEST ...]   (default: every test)
#   … -- env SCREENSHOT_DIR=/abs/dir scripts/uitest-each.sh testScreenshots testLapScreenshots
# Logs: .build/ui/<test>.log. Prints PASS/FAIL per test; exit 1 if any failed.
set -uo pipefail
cd "$(dirname "$0")/.."
SIM=${XCJOB_SIM_UDID:?run this as an xcjob job with --sim}
APP=com.samuelshuster.timersmax
RUNNER=com.samuelshuster.timersmax.uitests.xctrunner
mkdir -p .build/ui
if [ $# -eq 0 ]; then
  set -- $(sed -nE 's/^ *func (test[A-Za-z0-9]+)\(.*/\1/p' UITests/TimersUITests.swift)
fi
shots=${SCREENSHOT_DIR:-}
[ -n "$shots" ] && mkdir -p "$shots"
rc=0
xcrun simctl uninstall "$SIM" $APP 2>/dev/null
for t in "$@"; do
  log=.build/ui/$t.log
  TEST_RUNNER_SCREENSHOT_DIR=$shots TEST_RUNNER_TIMERS_SCREENSHOTS=${shots:+1} \
    xcodebuild -project Timers.xcodeproj -scheme Timers -destination "id=$SIM" -derivedDataPath .build/DerivedData \
    -testLanguage en -testRegion US "-only-testing:TimersUITests/TimersUITests/$t" test-without-building > "$log" 2>&1 &
  xb=$!
  for ((i = 0; i < 900; i++)); do
    kill -0 $xb 2>/dev/null || break
    grep -q "^Test Suite 'Selected tests' \(passed\|failed\)" "$log" && break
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
