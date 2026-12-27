#!/usr/bin/env bash
# Type-checks the app's targets with swiftc alone: no xcodebuild, no simulator, about a minute for all.
#   scripts/typecheck.sh [--release] [ios] [widgets] [watch] [watchwidgets] [watchuitests]      default: all
# --release: without the DEBUG condition, as in an archive (the UI tests are left out).
# On the Mac mini: xcjob run --kind check -- scripts/typecheck.sh watch
# Source lists mirror project.yml. Prints every error and warning; fails if any target has an error.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
conditions=(-D DEBUG)
all=(ios widgets watch watchwidgets watchuitests)
if [[ ${1:-} == --release ]]; then
    shift
    conditions=()
    all=(ios widgets watch watchwidgets)
fi
targets=("$@")
[[ $# -gt 0 ]] || targets=("${all[@]}")
out=$(mktemp -d "${TMPDIR:-/tmp}/typecheck.XXXXXX")
trap 'rm -rf "$out"' EXIT
common=(-swift-version 6 -strict-concurrency=complete -disable-sandbox ${conditions[@]+"${conditions[@]}"})

# kit SDK TRIPLE: the TimerKit module for one platform.
kit() {
    [[ -d $out/$1 ]] && return 0
    mkdir -p "$out/$1"
    xcrun --sdk "$1" swiftc -emit-module -module-name TimerKit -target "$2" "${common[@]}" -parse-as-library \
        -emit-module-path "$out/$1/TimerKit.swiftmodule" Packages/TimerKit/Sources/TimerKit/*.swift
}

# check NAME SDK TRIPLE FILE...
check() {
    local name=$1 sdk=$2 triple=$3
    shift 3
    kit "$sdk" "$triple" || { echo "FAIL TimerKit for $sdk"; return 1; }
    if xcrun --sdk "$sdk" swiftc -typecheck -module-name "$name" -target "$triple" "${common[@]}" -parse-as-library \
        -I "$out/$sdk" "${extra[@]+"${extra[@]}"}" "$@"; then
        echo "PASS $name"
    else
        echo "FAIL $name"
        return 1
    fi
}

swift_files() { find "$@" -name '*.swift' | sort; }
shared_watch() { find Shared -name '*.swift' -not -path 'Shared/Intents/*' -not -name TimerActivityAttributes.swift | sort; }

ios=(iphonesimulator arm64-apple-ios26.0-simulator)
watch=(watchsimulator arm64-apple-watchos26.0-simulator)
extra=()
failed=0
for target in "${targets[@]}"; do
    extra=()
    case $target in
        ios) check Timers "${ios[@]}" $(swift_files App Shared Sync) ;;
        widgets) check TimersWidgets "${ios[@]}" $(swift_files Widgets Shared) ;;
        watch) check TimersWatch "${watch[@]}" $(swift_files Watch Sync) $(shared_watch) Widgets/WidgetViews.swift \
            WatchWidgets/WatchTimersSource.swift WatchWidgets/ComplicationViews.swift ;;
        watchwidgets) check TimersWatchWidgets "${watch[@]}" $(swift_files WatchWidgets) $(shared_watch) \
            Sync/SyncStore.swift Widgets/WidgetViews.swift ;;
        watchuitests)
            platform=$(xcrun --sdk watchsimulator --show-sdk-platform-path)
            extra=(-F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib")
            check TimersWatchUITests "${watch[@]}" $(swift_files WatchUITests) ;;
        *) echo "unknown target $target" >&2; exit 2 ;;
    esac || failed=1
done
exit $failed
