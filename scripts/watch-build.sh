#!/usr/bin/env bash
# Generates the project and builds the watch app with its UI tests, then the iPhone app that embeds it (both for
# the simulator). Runs both even if the first fails, so one queue turn reports every error.
# On the Mac mini: xcjob run --kind build -- scripts/watch-build.sh [watch] [phone]
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH"
parts=("$@")
[[ $# -gt 0 ]] || parts=(watch phone)
# Inside an agentbox session the compiler can't sandbox its macro plugins (see README).
[[ -n ${AGENTBOX_MODE:-} && $AGENTBOX_MODE != raw ]] && export XCODE_XCCONFIG_FILE=$PWD/scripts/agentbox.xcconfig
xcodegen generate --quiet || exit 1
status=0
# Signed to run locally: without a signature the simulator gives the app no entitlements (App Group), refuses its
# intents (AppIntentsTesting error 803), and the test runner keeps Apple's template identity.
build() {
    xcodebuild -quiet -project Timers.xcodeproj -scheme "$1" -destination "$2" -configuration "${CONFIG:-Debug}" \
        -derivedDataPath .build/DerivedData CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
        ARCHS=arm64 "$3" || { echo "FAIL $1"; status=1; }
}
for part in "${parts[@]}"; do
    case $part in
        watch) build TimersWatch 'generic/platform=watchOS Simulator' build-for-testing ;;
        phone) build Timers 'generic/platform=iOS Simulator' build-for-testing ;;
        *) echo "unknown part $part" >&2; exit 2 ;;
    esac
done
exit $status
