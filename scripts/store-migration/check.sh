#!/usr/bin/env bash
# Release gate: a SwiftData store written by the released build must open in the current
# build with the same data, whether the app (writable, migrates) or the widget extension
# (read-only) touches it first.
#
# The released side (OldStore/) is built in a scratch package from the released commit's
# Models.swift and TimerKit, so its blobs are encoded exactly as the release wrote them.
# The current side uses the working tree's Models.swift and TimerKit. SWIFT overrides the swift command.
set -euo pipefail

released=5d017fd
package=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(git -C "$package" rev-parse --show-toplevel)

work=$(mktemp -d "${TMPDIR:-/tmp}/store-migration.XXXXXX")
trap 'rm -rf "$work"' EXIT

read -ra swift <<< "${SWIFT:-swift}"

# Released writer: its own package on the released TimerKit.
oldpkg=$work/oldpkg
mkdir -p "$oldpkg/Sources/MakeOldStore" "$work/oldkit"
git -C "$root" archive "$released" Packages/TimerKit | tar -x -C "$work/oldkit"
cp "$package"/OldStore/*.swift "$oldpkg/Sources/MakeOldStore/"
git -C "$root" show "$released:Shared/Models.swift" > "$oldpkg/Sources/MakeOldStore/Models.swift"
cat > "$oldpkg/Package.swift" <<PACKAGE
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "OldStore",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "$work/oldkit/Packages/TimerKit")],
    targets: [.executableTarget(name: "MakeOldStore", dependencies: [.product(name: "TimerKit", package: "TimerKit")])]
)
PACKAGE
"${swift[@]}" build --package-path "$oldpkg"
oldbin=$("${swift[@]}" build --package-path "$oldpkg" --show-bin-path | tail -n 1)

# Current reader.
cp "$root/Shared/Models.swift" "$package/Sources/OpenNewStore/Models.swift"
"${swift[@]}" build --package-path "$package"
bin=$("${swift[@]}" build --package-path "$package" --show-bin-path | tail -n 1)

mkdir "$work/old"
expected=$("$oldbin/MakeOldStore" "$work/old/Timers.store")
echo "released store:"
echo "$expected"

# Data lives in the store and its WAL; -shm is SQLite's scratch index, which readers rewrite.
# A missing WAL and an empty one hash the same.
store_hash() {
    shasum < "$1/Timers.store"
    { cat "$1/Timers.store-wal" 2>/dev/null || true; } | shasum
}

# open_new <dir> <mode>: sets $output and $status.
open_new() {
    status=0
    output=$("$bin/OpenNewStore" "$1/Timers.store" "$2") || status=$?
}

# Checks the last open_new; prints why it is wrong.
verify() {
    if [[ $status -ne 0 ]]; then
        echo "  $1: exit status $status"
    elif [[ $output != "$expected" ]]; then
        echo "  $1: data differs:"
        echo "$output"
    else
        return 0
    fi
    return 1
}

failed=0
report() {
    if [[ $2 -eq 0 ]]; then
        echo "PASS $1"
    else
        echo "FAIL $1"
        failed=1
    fi
}

echo "--- A: app first"
cp -R "$work/old" "$work/a"
result=0
open_new "$work/a" writable
verify "first writable open" || result=1
open_new "$work/a" writable
verify "second writable open" || result=1
report "A: app first" $result

echo "--- B: widget first"
cp -R "$work/old" "$work/b"
result=0
before=$(store_hash "$work/b")
open_new "$work/b" readonly
if [[ $status -eq 1 ]]; then
    # Refusing to open is fine for the widget, as long as it left the data alone.
    echo "  read-only open: failed"
    if [[ $(store_hash "$work/b") != "$before" ]]; then
        echo "  the failed read-only open changed the store files"
        result=1
    fi
else
    echo "  read-only open: opened"
    verify "read-only open" || result=1
fi
open_new "$work/b" writable
verify "writable open after read-only" || result=1
report "B: widget first" $result

exit $failed
