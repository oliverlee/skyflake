#!/usr/bin/env bash
set -euo pipefail

a="$TEST_TMPDIR/a"
b="$TEST_TMPDIR/b"
echo a > "$a"
echo b > "$b"

"$CMP" "$a" "$a"
if "$CMP" -s "$a" "$b"; then
  echo "'$CMP' doesn't find a difference between '$a' and '$b'" >&2
  exit 1
fi

if output=$("$DIFF" "$a" "$b"); then
  echo "'$DIFF' doesn't find a difference between '$a' and '$b'" >&2
  exit 1
fi
[[ "$output" == $'1c1\n< a\n---\n> b' ]]
