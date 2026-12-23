#!/usr/bin/env bash
# Check that resolving one indexed label fetches only that NAR repository.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"

tool="${store_paths[tool]}"
hash="$(store_path_hash "$tool")"
output_base="$("$BIT_BAZEL_BINARY" info output_base)"
index="$output_base/$("$BIT_BAZEL_BINARY" cquery --lockfile_mode=off \
  --output=files @skyflake_nar_index//:nars.txt)"
label="$(sed -n "s/^$hash //p" "$index")"
if [[ "$label" != @@* ]]; then
  echo "expected a canonical NAR label for $tool in $index" >&2
  exit 1
fi

# Checks that none of this run's indexed NAR repositories have been fetched.
# If $1 is a .narinfo label, skips the check for that label's repository.
# Other runs' repositories may remain in the shared output base.
check_unfetched_nars() {
  local indexed_hash indexed_label repository
  while read -r indexed_hash indexed_label; do
    if [[ "$indexed_label" == "${1:-}" ]]; then
      continue
    fi
    repository="${indexed_label#@@}"
    repository="${repository%%//*}"
    if [[ -d "$output_base/external/$repository" ]]; then
      echo "unexpected NAR repository fetch: $indexed_label" >&2
      exit 1
    fi
  done < "$index"
}
check_unfetched_nars

narinfo="$output_base/$("$BIT_BAZEL_BINARY" cquery --lockfile_mode=off \
  --output=files "$label")"
if [[ "$(sed -n 's/^StorePath: //p' "$narinfo")" != "$tool" ]]; then
  echo "expected $label to describe $tool" >&2
  exit 1
fi
grep --fixed-strings --line-regexp "$tool" "${narinfo%/*}/runtime_closure.txt"
check_unfetched_nars "$label"
