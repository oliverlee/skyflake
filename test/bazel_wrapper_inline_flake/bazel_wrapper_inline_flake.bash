#!/usr/bin/env bash
#
# Runs `mod deps` with a nested Bazel and the module '$MODULE'.

set -euo pipefail

mkdir -p bazel_wrapper_inline_flake_test
cp "$RUNFILES_DIR/$WORKSPACE_BAZELRC" bazel_wrapper_inline_flake_test/.bazelrc
cp "$RUNFILES_DIR/$MODULE" bazel_wrapper_inline_flake_test/MODULE.bazel
cd bazel_wrapper_inline_flake_test

# The test expects the error in the output, not the status.
"$BIT_BAZEL_BINARY" mod deps --lockfile_mode=off || true
