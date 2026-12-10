#!/usr/bin/env bash
#
# Fails if a doc differs from `<doc>_generated.md`.

set -euo pipefail

status=0
for generated in "$@"; do
  doc="${generated%_generated.md}.md"
  if [[ "$(< "$generated")" != "$(< "$doc")" ]]; then
    echo "'$doc' is stale" >&2
    status=1
  fi
done

if ((status)); then
  printf 'Run:\n\n  bazelisk run //docs:update\n\n' >&2
fi
exit "$status"
