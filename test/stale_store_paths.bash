#!/usr/bin/env bash
#
# Adds a package to the flake of the nix_packages example, and runs the tests
# with `--lockfile_mode=error` and the stale store paths in 'MODULE.bazel.lock'.

set -euo pipefail

sed -i.bak 's/inherit (pkgs)/inherit (pkgs) jq/' tools/nix/packages.nix

# The test expects the error in the output, not the status.
# shellcheck disable=SC2086
"$BIT_BAZEL_BINARY" test $BAZEL_OPTS \
  --lockfile_mode=error \
  //... || true
