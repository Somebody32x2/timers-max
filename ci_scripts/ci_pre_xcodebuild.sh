#!/bin/bash
# Written by cloudbuild, only into test builds. Ends xcodebuild when a step takes too long: nothing outside can cancel a
# run, and a hung test would use up the month's hours.
set -euo pipefail
. "$(dirname "$0")/expect.sh"
export SECONDS_MAX
SECONDS_MAX=$(awk "BEGIN { print $STEP_MAX_MIN * 60 }")
nohup bash -c 'sleep "$SECONDS_MAX"; pkill -x xcodebuild; sleep 20; pkill -9 -x xcodebuild' >/dev/null 2>&1 </dev/null &
echo "cloudbuild: this step is ended after $STEP_MAX_MIN min"
