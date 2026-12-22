#!/usr/bin/env bash
# On a Bazel cache miss, the NAR repository builds the tool locally to export
# its archive. Check that the package repository reuses the resulting store path.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"
trap cleanup_import EXIT

# Clear remote builders but leave local builds enabled for the NAR repository.
export NIX_CONFIG="${NIX_CONFIG:-}
substituters =
extra-substituters =
builders =
"
"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  @test__tool//:result 2>&1 | tee build.log

# The package rule logs "fetched" when it links the existing output. Its
# fallback would also succeed, but would log "built" even if Nix reused it.
grep --quiet --fixed-strings "fetched '${store_paths[tool]}'" build.log
