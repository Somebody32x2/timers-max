#!/usr/bin/env bash
# Everything about the watch app that needs no simulator, in one queue turn: TimerKit tests, sync tests,
# type check of all targets. Goes on after a failure so one run reports everything; fails if anything failed.
# On the Mac mini: xcjob run --kind unit -- scripts/watch-gate.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
failed=()
step() {
    echo "=== $1"
    shift
    "$@" || failed+=("$*")
}
step "TimerKit" swift test --package-path Packages/TimerKit
step "Sync" Packages/SyncTests/test.sh
step "Type check" scripts/typecheck.sh
step "Type check, as in an archive" scripts/typecheck.sh --release
if [[ ${#failed[@]} -gt 0 ]]; then
    printf 'FAILED: %s\n' "${failed[@]}"
    exit 1
fi
echo "ALL PASSED"
