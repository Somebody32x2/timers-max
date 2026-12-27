#!/usr/bin/env bash
# Links the apps' shared and sync sources into Sources/SyncCore (all of them, so a file added there is never missed)
# and runs the tests on macOS. No simulator needed.
set -euo pipefail
package=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$package/../.." && pwd)
sources=$package/Sources/SyncCore
rm -rf "$sources"
mkdir -p "$sources"
for file in "$root"/Shared/*.swift "$root"/Sync/*.swift; do
    case ${file##*/} in
        # ActivityKit and WatchConnectivity do not exist on macOS; the demo peer is for the simulator.
        TimerActivityAttributes.swift | WatchSessionTransport.swift | DemoPeer.swift) continue ;;
        # A copy whose app-group folder is the temporary one: the real one is the installed apps'.
        AppGroup.swift)
            sed 's/FileManager\.default\.containerURL(forSecurityApplicationGroupIdentifier: identifier)/Optional(URL.temporaryDirectory)/' \
                "$file" > "$sources/AppGroup.swift"
            grep -q 'Optional(URL.temporaryDirectory)' "$sources/AppGroup.swift" || { echo "AppGroup.containerURL changed: adapt test.sh" >&2; exit 1; }
            continue ;;
    esac
    ln -s "../../../../${file#"$root"/}" "$sources/"
done
swift build --build-tests --package-path "$package"
# The code under test writes settings to the app group's defaults: with a scratch home the Mac's real ones stay untouched.
home=$(mktemp -d "${TMPDIR:-/tmp}/synctests.XXXXXX")
trap 'rm -rf "$home"' EXIT
CFFIXED_USER_HOME=$home swift test --skip-build --package-path "$package"
