#!/bin/bash
# Written by cloudbuild. After an archive: every bundle has the requested version, the bundle IDs are the expected
# set, and the required entitlements and Info.plist keys are there.
set -euo pipefail
[[ ${CI_XCODEBUILD_ACTION:-archive} == archive && -n ${CI_ARCHIVE_PATH:-} ]] || exit 0   # nothing to check in a test build
[[ ${CI_XCODEBUILD_EXIT_CODE:-0} == 0 ]] || exit 0   # the archive failed by itself: keep its error
. "$(dirname "$0")/expect.sh"
PLISTBUDDY=${PLISTBUDDY:-/usr/libexec/PlistBuddy}
CODESIGN=${CODESIGN:-codesign}
die() { echo "cloudbuild: $*" >&2; exit 1; }
plist_get() { "$PLISTBUDDY" -c "Print :$2" "$1" 2>/dev/null || true; }

apps=("$CI_ARCHIVE_PATH"/Products/Applications/*.app)
[[ ${#apps[@]} == 1 && -d ${apps[0]} ]] || die "expected one app in the archive"
found="" build=""
while IFS= read -r bundle; do
    plist="$bundle/Info.plist"
    id=$(plist_get "$plist" CFBundleIdentifier)
    version=$(plist_get "$plist" CFBundleShortVersionString)
    echo "cloudbuild: ${bundle##*/} $id $version"
    [[ $version == "$VERSION" ]] || die "$id has version '$version', requested $VERSION"
    number=$(plist_get "$plist" CFBundleVersion)
    [[ $number == "${build:=$number}" ]] || die "$id has build number '$number', another bundle has '$build'"
    found+="$id"$'\n'
    for pair in $REQUIRE_INFO_VALUES; do
        [[ ${pair%%:*} == "$id" ]] || continue
        key=${pair#*:} want=${pair#*=} key=${key%%=*}
        have=$(plist_get "$plist" "$key")
        [[ $have == "$want" ]] || die "$id has $key '$have', expected '$want'"
    done
    for pair in $REQUIRE_FILES; do
        [[ ${pair%%:*} != "$id" || -f $bundle/${pair#*:} ]] || die "$id has no ${pair#*:}"
    done
    for pair in $REQUIRE_INFO_KEYS; do
        [[ ${pair%%:*} != "$id" ]] || [[ -n $(plist_get "$plist" "${pair#*:}") ]] || die "$id has no ${pair#*:}"
    done
    entitlements=""
    for pair in $REQUIRE_ENTITLEMENTS; do
        [[ ${pair%%:*} == "$id" ]] || continue
        [[ -n $entitlements ]] || entitlements=$("$CODESIGN" -d --entitlements - --xml "$bundle" 2>/dev/null || true)
        [[ $entitlements == *"<key>${pair#*:}</key>"* ]] || die "$id lacks the entitlement ${pair#*:}"
    done
done < <(find "${apps[0]}" \( -name '*.app' -o -name '*.appex' \) -type d)
got=$(printf '%s' "$found" | sort)
want=$(printf '%s\n' $BUNDLE_IDS | sort)
[[ $got == "$want" ]] || die "bundle IDs differ; got: $(echo $got) expected: $(echo $want)"
echo "cloudbuild: archive checks passed, $VERSION"
