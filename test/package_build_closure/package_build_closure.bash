#!/usr/bin/env bash
#
# Sets up a workspace with the module and flake for the package build closure
# test, then copies the file identified by '$LABEL' to '$OUT'.

set -euo pipefail

mkdir -p package_build_closure_test/flake
cp "$EXECUTION_ROOT/$WORKSPACE_BAZELRC" package_build_closure_test/.bazelrc
cp "$EXECUTION_ROOT/$MODULE" package_build_closure_test/MODULE.bazel
cp "$EXECUTION_ROOT/$FLAKE" package_build_closure_test/flake/flake.nix
cp "$EXECUTION_ROOT/$SOURCE" package_build_closure_test/flake/source.txt
touch package_build_closure_test/BUILD.bazel
cd package_build_closure_test

output_base="$("$BIT_BAZEL_BINARY" info output_base)"
cp "$output_base/$("$BIT_BAZEL_BINARY" cquery \
  --lockfile_mode=off \
  --output=files \
  "$LABEL")" "$OUT"
