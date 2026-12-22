#!/usr/bin/env bash
# Check that SKYFLAKE_REQUIRE_CACHE_FETCH stops the tool's NAR repository from
# building the tool's missing store path.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"

tool="${store_paths[tool]}"
hash="$(store_path_hash "$tool")"

# No binary cache has the tool's salted store path.
if "$BIT_BAZEL_BINARY" build \
    --lockfile_mode=off \
    --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1 \
    "@skyflake_nar__$hash//:$hash.narinfo" 2>&1 | tee build.log; then
  echo "the build succeeded, but SKYFLAKE_REQUIRE_CACHE_FETCH=1 should fail it without the tool in a binary cache" >&2
  exit 1
fi
grep --quiet --fixed-strings "unable to find '$tool' in a binary cache" build.log

# --print-invalid prints the tool's path only if it is missing.
invalid="$(nix-store --check-validity --print-invalid "$tool")"
if [[ "$invalid" != "$tool" ]]; then
  echo "expected $tool to be absent from the Nix store" >&2
  exit 1
fi
