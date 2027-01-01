#!/usr/bin/env bash
# Type-checks the app's targets with swiftc alone: no xcodebuild, no simulator, about a minute for all.
#   scripts/typecheck.sh [--release] [ios] [widgets] [watch] [watchwidgets] [uitests] [watchuitests]      default: all
# --release: without the DEBUG condition, as in an archive (the UI tests are left out).
# On the Mac mini: xcjob run --kind check -- scripts/typecheck.sh watch
# Source lists mirror project.yml. Prints every error and warning; fails if any target has an error.
# Also extracts the App Intents metadata, whose rules (unique query names, what a schema's entity needs) only a build
# checks otherwise.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
conditions=(-D DEBUG)
all=(ios widgets watch watchwidgets uitests watchuitests)
# Widget views the app draws in its debug gallery; not part of its Release build.
gallery=(Widgets/OneTimerWidget.swift Widgets/PresetsWidget.swift Widgets/RunningTimersWidget.swift
    Widgets/WidgetViews.swift)
if [[ ${1:-} == --release ]]; then
    shift
    conditions=()
    gallery=()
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

# metadata NAME SDK TRIPLE FAMILY FILE...: the App Intents rules, checked as Xcode's build does.
metadata() {
    local name=$1 sdk=$2 triple=$3 family=$4 dir=$out/$1.intents
    shift 4
    mkdir -p "$dir"
    echo '["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutProviding","AppShortcutsProvider","AppUnionValue","AppUnionValueCasesProviding","DynamicOptionsProvider","EntityQuery","ExtensionPointDefining","IntentValueQuery","Resolver","TransientEntity","_AssistantIntentsProvider","_GenerativeFunctionExtractable","_IntentValueRepresentable"]' >"$dir/protocols.json"
    printf '%s\n' "${@/#/$PWD/}" >"$dir/sources"
    echo "$dir/values.swiftconstvalues" >"$dir/values"
    xcrun --sdk "$sdk" swiftc -emit-module -emit-module-path "$dir/$name.swiftmodule" -module-name "$name" \
        -target "$triple" "${common[@]}" -parse-as-library -whole-module-optimization -I "$out/$sdk" \
        -emit-const-values-path "$dir/values.swiftconstvalues" \
        -Xfrontend -const-gather-protocols-file -Xfrontend "$dir/protocols.json" "$@" >"$dir/log" 2>&1 \
        && [[ -s $dir/values.swiftconstvalues ]] || { tail -n 5 "$dir/log"; echo "FAIL $name intents: no values"; return 1; }
    xcrun appintentsmetadataprocessor --output "$dir" --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
        --module-name "$name" --sdk-root "$(xcrun --sdk "$sdk" --show-sdk-path)" \
        --xcode-version "$(xcodebuild -version | sed -n 's/^Build version //p')" --platform-family "$family" \
        --deployment-target 26.0 --target-triple "$triple" --source-file-list "$dir/sources" \
        --swift-const-vals-list "$dir/values" --force >"$dir/log" 2>&1
    grep -E "error:" "$dir/log" && { echo "FAIL $name intents"; return 1; }
    [[ -s $dir/Metadata.appintents/extract.actionsdata ]] || { tail -n 5 "$dir/log"; echo "FAIL $name intents: no metadata"; return 1; }
    echo "PASS $name intents"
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
        ios)
            files=($(swift_files App Shared Sync) ${gallery[@]+"${gallery[@]}"})
            check Timers "${ios[@]}" "${files[@]}" && metadata Timers "${ios[@]}" iOS "${files[@]}" ;;
        widgets)
            files=($(swift_files Widgets Shared))
            check TimersWidgets "${ios[@]}" "${files[@]}" && metadata TimersWidgets "${ios[@]}" iOS "${files[@]}" ;;
        watch)
            files=($(swift_files Watch Sync) $(shared_watch) Widgets/WidgetViews.swift
                WatchWidgets/WatchTimersSource.swift WatchWidgets/ComplicationViews.swift
                WatchWidgets/StartPresetsWidget.swift)
            check TimersWatch "${watch[@]}" "${files[@]}" && metadata TimersWatch "${watch[@]}" watchOS "${files[@]}" ;;
        watchwidgets)
            files=($(swift_files WatchWidgets) $(shared_watch) Sync/SyncStore.swift Widgets/WidgetViews.swift
                Watch/Intents/WatchStartIntents.swift)
            check TimersWatchWidgets "${watch[@]}" "${files[@]}" \
                && metadata TimersWatchWidgets "${watch[@]}" watchOS "${files[@]}" ;;
        uitests)
            platform=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)
            extra=(-F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib")
            check TimersUITests "${ios[@]}" $(swift_files UITests) ;;
        watchuitests)
            platform=$(xcrun --sdk watchsimulator --show-sdk-platform-path)
            extra=(-F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib")
            check TimersWatchUITests "${watch[@]}" $(swift_files WatchUITests) ;;
        *) echo "unknown target $target" >&2; exit 2 ;;
    esac || failed=1
done
exit $failed
