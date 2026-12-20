#!/usr/bin/env bash
# Compare the exported cache with Nix's cache and import the signed closure.

set -euo pipefail

fixture="$PWD/$1"
diff="$PWD/$2"
cd "$TEST_TMPDIR"

# `check_closure tool library data` checks that the tool's runtime_closure.txt
# lists exactly the store paths of the tool, the library and the data file.
check_closure() {
  local package
  for package in "$@"; do
    cat "$fixture/$package-path"
  done | sort > expected.paths
  "$diff" -u expected.paths "$fixture/$1-closure"
}

check_closure tool library data
check_closure library data
check_closure data

for reference in "$fixture/reference-cache/"*.narinfo; do
  narinfo="$fixture/cache/${reference##*/}"
  # Deriver is optional and can differ between local stores.
  sed '/^Deriver: /d' "$reference" | sort > expected.fields
  sort "$narinfo" > actual.fields
  "$diff" -u expected.fields actual.fields

  url="$(sed -n 's/^URL: //p' "$reference")"
  "$diff" --brief "$fixture/reference-cache/$url" "$fixture/cache/$url"
done

# Request only the tool from the combined test cache. In an empty store,
# Nix must follow the tool's reference to the library and the library's
# reference to the data, verifying all three signatures with the test key.
nix --extra-experimental-features nix-command copy \
  --from "file://$fixture/cache" --to "local?root=$PWD/consumer" \
  --option require-sigs true --option trusted-public-keys "$(< "$fixture/test.pub")" \
  "$(< "$fixture/tool-path")"
