#!/usr/bin/env bash
#
# Copies $1 to $2 in the workspace of `bazelisk run`. Sets the executable bit of
# $2 if $3 is `executable`.

set -euo pipefail

cat "$1" > "$BUILD_WORKSPACE_DIRECTORY/$2"
if [[ "${3-}" == executable ]]; then
  chmod +x "$BUILD_WORKSPACE_DIRECTORY/$2"
fi
echo "updated '$2'"
