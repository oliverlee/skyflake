#!/usr/bin/env bash
#
# Builds '$OUTPUT' of '$PACKAGE' of the flake in 'test/package/flake/' for the
# test named '$TEST'. With 'SKYFLAKE_VERBOSE', `flake_package` prints whether it
# fetches or builds the output. If '$REQUIRE_CACHE_FETCH' is set, the build
# fails instead of building the package. If '$NEEDS_LOCKFILE' is set,
# `bazel mod deps` records the store paths in the lockfile first.

set -euo pipefail

# The Nix daemon ignores substituters from a user it doesn't trust.
# Some versions of Nix print `"trusted":1`.
if [[ "$EXPECT" == fetch ]]; then
  store_info=$(nix store info --json)
  if [[ ! "$store_info" =~ \"trusted\":(true|1) ]]; then
    echo "Nix doesn't trust this user: add it to 'trusted-users' in nix.conf" >&2
    echo "$store_info" >&2
    exit 1
  fi
fi

mkdir -p package_test/flake
cp "$RUNFILES_DIR/$WORKSPACE_BAZELRC" package_test/.bazelrc
cp "$RUNFILES_DIR/$MODULE" package_test/MODULE.bazel
touch package_test/BUILD.bazel
cp "$RUNFILES_DIR/$FLAKE" package_test/flake/flake.nix
printf %s "$TEST" > package_test/flake/name
echo "$TEST $(date +%s)" > package_test/flake/timestamp
cd package_test

store_path="$(nix eval --raw "path:$PWD/flake#$PACKAGE.$OUTPUT.outPath")"

# The out link of an earlier run is a garbage collector root of the package.
delete_package() {
  "$BIT_BAZEL_BINARY" clean --expunge
  if nix path-info "$store_path" > /dev/null 2>&1; then
    nix store delete "$store_path"
  fi
}

delete_package
trap delete_package EXIT

if [[ -n "${NEEDS_LOCKFILE:-}" ]]; then
  "$BIT_BAZEL_BINARY" mod deps --lockfile_mode=update > /dev/null
  # a new server, which reads the lockfile instead of reusing the extension
  # result
  "$BIT_BAZEL_BINARY" shutdown
  lockfile_mode=error
else
  lockfile_mode=off
fi

"$BIT_BAZEL_BINARY" build \
  --lockfile_mode="$lockfile_mode" \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH="${REQUIRE_CACHE_FETCH:-}" \
  "@test//package:$FILE" || [[ -n "${REQUIRE_CACHE_FETCH:-}" ]]
