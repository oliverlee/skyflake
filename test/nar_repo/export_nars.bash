#!/usr/bin/env bash
#
# Combine the tool, library and data NARs in cache/ so Nix can fetch them
# from one URL. reference-cache/ holds the same packages copied by Nix.

set -euo pipefail

fixture_inputs="$EXECUTION_ROOT"
source "$fixture_inputs/$SETUP"

nix build --no-link "path:$PWD/flake#packages.$system.tool^result"
# https://nix.dev/manual/nix/stable/command-ref/new-cli/nix3-key-generate-secret
nix key generate-secret --key-name skyflake-test > test.sec
nix key convert-secret-to-public < test.sec > test.pub
# https://nix.dev/manual/nix/2.26/command-ref/new-cli/nix3-store-sign
nix store sign --recursive --key-file test.sec "${store_paths[tool]}"

output_base="$("$BIT_BAZEL_BINARY" info output_base)"
mkdir -p "$OUT/cache/nar"
cp test.pub "$OUT/"
nix copy --to "file://$OUT/reference-cache?compression=none" "${store_paths[tool]}"
cp "$OUT/reference-cache/nix-cache-info" "$OUT/cache/"

for package in "${tool_runtime_packages[@]}"; do
  hash="$(store_path_hash "${store_paths[$package]}")"
  label="@skyflake_nar__$hash//:$hash.narinfo"
  file="$("$BIT_BAZEL_BINARY" cquery --lockfile_mode=off --output=files "$label")"
  narinfo="$output_base/$file"

  printf '%s\n' "${store_paths[$package]}" > "$OUT/$package-path"
  cp "${narinfo%/*}/runtime_closure.txt" "$OUT/$package-closure"

  url="$(sed -n 's/^URL: //p' "$narinfo")"
  cp "$narinfo" "$OUT/cache/"
  cp "${narinfo%/*}/$url" "$OUT/cache/$url"
done
