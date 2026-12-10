#!/usr/bin/env bash

set -euo pipefail

for generated in "$@"; do
  doc="${generated%_generated.md}.md"
  cat "$generated" > "$BUILD_WORKSPACE_DIRECTORY/$doc"
  echo "updated '$doc'"
done
