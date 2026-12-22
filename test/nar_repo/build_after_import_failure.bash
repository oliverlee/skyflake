#!/usr/bin/env bash
# Corrupt the tool's .narinfo so Nix rejects it. Check that the package fetch
# fails with SKYFLAKE_REQUIRE_CACHE_FETCH=1 and builds from the flake otherwise.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"
trap cleanup_import EXIT

"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  "${narinfo_labels[@]}"
delete_packages_and_derivers_from_store "${packages[@]}"

# Without substituters, a normal Nix fetch fails, so the package repository
# tries the import. Without remote builders, the build that the second run
# allows happens on this machine.
export NIX_CONFIG="${NIX_CONFIG:-}
substituters =
extra-substituters =
builders =
"

# Override the tool's NAR repository with an edited copy, rather than editing
# Bazel's files in the output base.
hash="$(store_path_hash "${store_paths[tool]}")"
narinfo="$(
  "$BIT_BAZEL_BINARY" cquery \
    "${import_test_options[@]}" \
    --output=files \
    "@skyflake_nar__$hash//:$hash.narinfo"
)"
output_base="$("$BIT_BAZEL_BINARY" info output_base)"
repo_dir="$output_base/${narinfo%/*}"
cp -R "$repo_dir" invalid-nar
sed 's/^Compression: .*/Compression: skyflake-test-invalid/' \
  "$repo_dir/$hash.narinfo" > "invalid-nar/$hash.narinfo"

# Bazel 8.9 needs the canonical name, the basename of the repository directory.
tool_nar_repo="${repo_dir##*/}"

# Nix rejects the .narinfo and SKYFLAKE_REQUIRE_CACHE_FETCH=1 forbids a build,
# so this build must fail.
if "$BIT_BAZEL_BINARY" build \
    "${import_test_options[@]}" \
    --override_repository="$tool_nar_repo=$PWD/invalid-nar" \
    --repo_env=SKYFLAKE_VERBOSE=1 \
    --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1 \
    @test__tool//:result 2>&1 | tee require_cache_fetch.log; then
  echo "the build succeeded, but SKYFLAKE_REQUIRE_CACHE_FETCH=1 should fail it after Nix rejects the .narinfo" >&2
  exit 1
fi
grep --quiet \
  "^Error in fail: unable to find the store path of 'tool^result' in a binary cache: .*skyflake-test-invalid" \
  require_cache_fetch.log

"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  --override_repository="$tool_nar_repo=$PWD/invalid-nar" \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  @test__tool//:result 2>&1 | tee allow_build.log
grep --quiet "built 'tool^result' from the flake: .*skyflake-test-invalid" allow_build.log
