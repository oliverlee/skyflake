#!/usr/bin/env bash
# Compare the exported cache with Nix's cache and import the signed closure.

set -euo pipefail

fixture="$PWD/$1"
diff="$PWD/$2"
cd "$TEST_TMPDIR"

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
# Nix must follow the References field in the tool's .narinfo to fetch the
# library and verify both signatures with the test public key.
nix --extra-experimental-features nix-command copy \
  --from "file://$fixture/cache" --to "local?root=$PWD/consumer" \
  --option require-sigs true --option trusted-public-keys "$(< "$fixture/test.pub")" \
  "$(< "$fixture/tool-path")"
