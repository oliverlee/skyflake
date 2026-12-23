#!/usr/bin/env bash
# Fetch the data from a signed Nix cache and import the library and tool from
# their Bazel NAR repositories. Neither cache holds the full runtime closure.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"
trap cleanup_import EXIT

binary_cache="$PWD/binary_cache"
secret_key="$PWD/secret_key"
mkdir -p "$binary_cache"
echo "StoreDir: /nix/store" > "$binary_cache/nix-cache-info"
nix key generate-secret --key-name skyflake-nar-test > "$secret_key"
public_key="$(nix key convert-secret-to-public < "$secret_key")"

nix build --no-link "path:$PWD/flake#packages.$system.data^result"
nix copy --to "file://$binary_cache?secret-key=$secret_key" "${store_paths[data]}"

# Build the tool and library into their NAR repositories.
"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  "${narinfo_labels[tool]}" \
  "${narinfo_labels[library]}"
delete_packages_and_derivers_from_store "${packages[@]}"

# Only this cache has the data, and no Nix cache has the library or tool.
export NIX_CONFIG="${NIX_CONFIG:-}
substituters = file://$binary_cache
extra-trusted-public-keys = $public_key
"
"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1 \
  @test__tool//:result 2>&1 | tee build.log
if grep --quiet --fixed-strings "could not fetch all runtime dependencies" build.log; then
  echo "Nix should skip the unavailable library without reporting an error" >&2
  exit 1
fi
nix-store --check-validity "${store_paths[tool]}" "${store_paths[library]}" "${store_paths[data]}"

nar_repo_fetched "${store_paths[tool]}"
nar_repo_fetched "${store_paths[library]}"
if nar_repo_fetched "${store_paths[data]}"; then
  echo "Bazel fetched the data's NAR repository despite the Nix substituter" >&2
  exit 1
fi
