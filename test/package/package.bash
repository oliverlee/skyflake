#!/usr/bin/env bash
#
# Builds '$OUTPUT' of '$PACKAGE' of the flake in 'test/package/flake/' for the
# test named '$TEST'. With 'SKYFLAKE_VERBOSE', `flake_package` prints whether it
# fetches or builds the output. If '$EXPECT' is `fetch`, the test copies the
# package to a local binary cache first. If '$REQUIRE_CACHE_FETCH' is set, a
# build fails instead of building the package, and Nix must not try a remote
# builder either. If '$NEEDS_LOCKFILE' is set, `bazel mod deps` records the
# store paths in the lockfile first.

set -euo pipefail

# The Nix daemon ignores substituters and remote builders from a user it
# doesn't trust. Some versions of Nix print `"trusted":1`.
if [[ "$EXPECT" != build ]]; then
  store_info=$(nix store info --json)
  if [[ ! "$store_info" =~ \"trusted\":(true|1) ]]; then
    echo "Nix doesn't trust this user: add it to 'trusted-users' in nix.conf" >&2
    echo "$store_info" >&2
    exit 1
  fi
fi

# The test's binary cache and the key that signs its store paths. The cache
# directory exists before Nix reads it: the Nix daemon would otherwise create it
# as its own user, and the test couldn't delete it.
binary_cache="$PWD/binary_cache"
secret_key="$PWD/secret_key"
mkdir -p "$binary_cache"
echo "StoreDir: /nix/store" > "$binary_cache/nix-cache-info"
nix key generate-secret --key-name skyflake-package-test > "$secret_key"
public_key="$(nix key convert-secret-to-public < "$secret_key")"

module="$(< "$RUNFILES_DIR/$MODULE")"
module="${module//\{BINARY_CACHE\}/file://$binary_cache}"
module="${module//\{PUBLIC_KEY\}/$public_key}"

mkdir -p package_test/flake
cp "$RUNFILES_DIR/$WORKSPACE_BAZELRC" package_test/.bazelrc
printf '%s\n' "$module" > package_test/MODULE.bazel
touch package_test/BUILD.bazel
cp "$RUNFILES_DIR/$FLAKE" package_test/flake/flake.nix
printf %s "$TEST" > package_test/flake/name
echo "$TEST $(date +%s)" > package_test/flake/timestamp
cd package_test

store_path="$(nix eval --raw "path:$PWD/flake#$PACKAGE.$OUTPUT.outPath")"

if [[ "$EXPECT" == fetch ]]; then
  nix build --no-link "path:$PWD/flake#$PACKAGE^$OUTPUT"
  nix copy --to "file://$binary_cache?secret-key=$secret_key" "$store_path"
fi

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

# SKYFLAKE_REQUIRE_CACHE_FETCH=1 must also stop Nix from using a remote builder.
# Configure one that doesn't exist: if Nix tried it, the SSH or DNS error would
# name its host in the log. The `.invalid` domain fails the DNS lookup at once,
# so the test doesn't wait for a timeout.
if [[ -n "${REQUIRE_CACHE_FETCH:-}" ]]; then
  export NIX_CONFIG="${NIX_CONFIG:-}
builders = ssh://skyflake-test.invalid
"
fi

"$BIT_BAZEL_BINARY" build \
  --lockfile_mode="$lockfile_mode" \
  --repo_env=NIX_CONFIG \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH="${REQUIRE_CACHE_FETCH:-}" \
  "@test//package:$FILE" 2>&1 | tee build.log || [[ -n "${REQUIRE_CACHE_FETCH:-}" ]]
# The build fails whether or not Nix tries the remote builder, so only the log
# shows whether it did.
if grep --quiet skyflake-test.invalid build.log; then
  echo "Nix tried the remote builder, but SKYFLAKE_REQUIRE_CACHE_FETCH=1 should disable it" >&2
  exit 1
fi
