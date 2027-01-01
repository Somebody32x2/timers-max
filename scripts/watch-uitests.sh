#!/usr/bin/env bash
# Runs the watch UI tests on a booted watch simulator, one xcodebuild run per test; the tests write their screenshots.
#   scripts/watch-uitests.sh UDID [OUTPUT_FOLDER]     builds first, so the tests always run on the current code
# On the Mac mini: xcjob run --kind ui --sim "Side Apple Watch" -- scripts/watch-uitests.sh '{sim}' FOLDER
# ONLY="testName otherTest" limits the run to those tests.
# One run per test, ended by simctl, for the same reason as in scripts/uitest-each.sh: inside an agentbox session
# XCTest can end neither the app ("Failed to terminate") nor its own runner (xcodebuild then never exits).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
udid=$1 out=${2:-.build/watch-shots}
app=com.samuelshuster.timersmax.watchkitapp
runner=com.samuelshuster.timersmax.watchuitests.xctrunner
logs=.build/watch-ui
scripts/watch-build.sh watch || exit 1
rm -rf "$logs"
mkdir -p "$logs" "$out" || exit 1
out=$(cd "$out" && pwd)   # the tests write there themselves
status=0
for test in ${ONLY:-$(sed -nE 's/^ *func (test[A-Za-z0-9]+)\(.*/\1/p' WatchUITests/TimersWatchUITests.swift)}; do
    log=$logs/$test.log
    TEST_RUNNER_SCREENSHOT_DIR=$out xcodebuild -project Timers.xcodeproj -scheme TimersWatch -destination "id=$udid" \
        -derivedDataPath .build/DerivedData -resultBundlePath "$logs/$test.xcresult" \
        "-only-testing:TimersWatchUITests/TimersWatchUITests/$test" test-without-building >"$log" 2>&1 &
    pid=$!
    # At most 400 s, so that a hung test still prints before the job queue takes the job for stalled.
    for ((s = 0; s < 400; s++)); do
        kill -0 $pid 2>/dev/null || break
        grep -qE "^Test Suite 'Selected tests' (passed|failed)" "$log" && break
        sleep 1
    done
    xcrun simctl terminate "$udid" $runner >/dev/null 2>&1
    for ((i = 0; i < 8; i++)); do kill -0 $pid 2>/dev/null || break; sleep 1; done
    kill $pid 2>/dev/null
    wait $pid 2>/dev/null
    xcrun simctl terminate "$udid" $app >/dev/null 2>&1
    seconds=$(sed -nE 's/^Test Case .* passed \(([0-9.]+) seconds\).*/\1/p' "$log")
    if [[ -n $seconds ]]; then
        echo "PASS $test ($seconds s)"
    else
        echo "FAIL $test"
        # A hang or a crash may leave no error line: then the end of the log says most.
        { grep -E "error:" "$log" || tail -n 5 "$log"; } | head -n 4 | cut -c1-300
        # Why a process of ours ended; the test only says that it did.
        grep -q "Critical process" "$log" && xcrun simctl spawn "$udid" log show --last 8m --style compact \
            --predicate 'eventMessage CONTAINS "Fatal error"' 2>/dev/null | cut -c1-300 | tail -n 3
        status=1
    fi
    grep -h "^PAGED" "$log"
done
exit $status
