#!/bin/bash
# Written by cloudbuild. Xcode Cloud runs it after the clone.
set -euo pipefail
. "$(dirname "$0")/expect.sh"
echo "cloudbuild: $APP $VERSION from source commit $SOURCE; branch ${CI_BRANCH:-?}, commit ${CI_COMMIT:-?}"
sw_vers || true
xcodebuild -version || true
[[ ${CI_BRANCH:-} == "$BRANCH" ]] || { echo "cloudbuild: only the branch $BRANCH is built here, not '${CI_BRANCH:-}'" >&2; exit 1; }
