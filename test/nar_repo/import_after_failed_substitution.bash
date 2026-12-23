#!/usr/bin/env bash
# Fetch the data from a signed Nix cache even though the library's download
# from the same cache fails, and import the library and tool from their Bazel
# NAR repositories.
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

nix build --no-link "path:$PWD/flake#packages.$system.library^result"
nix copy --to "file://$binary_cache?secret-key=$secret_key" "${store_paths[library]}"

# Simulate a cache that evicted the library's NAR but kept its .narinfo, e.g.
# after garbage collection. Nix then tries the download and fails.
library_narinfo="$binary_cache/$(store_path_hash "${store_paths[library]}").narinfo"
rm "$binary_cache/$(sed -n 's/^URL: //p' "$library_narinfo")"

# Build the tool and library into their NAR repositories.
"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  "${narinfo_labels[tool]}" \
  "${narinfo_labels[library]}"
delete_packages_and_derivers_from_store "${packages[@]}"

export NIX_CONFIG="${NIX_CONFIG:-}
substituters = file://$binary_cache
extra-trusted-public-keys = $public_key
"
"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1 \
  @test__tool//:result 2>&1 | tee build.log
grep --quiet --fixed-strings "could not fetch all runtime dependencies" build.log
nix-store --check-validity "${store_paths[tool]}" "${store_paths[library]}" "${store_paths[data]}"

nar_repo_fetched "${store_paths[tool]}"
nar_repo_fetched "${store_paths[library]}"
if nar_repo_fetched "${store_paths[data]}"; then
  echo "Bazel fetched the data's NAR repository despite the Nix substituter" >&2
  exit 1
fi
