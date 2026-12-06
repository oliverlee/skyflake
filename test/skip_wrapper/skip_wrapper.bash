#!/usr/bin/env bash
#
# Builds `//:path` with a nested Bazel in a workspace without '.skyflake/':
# first through `tools/bazel` with 'SKYFLAKE_SKIP_WRAPPER' set, then without
# `tools/bazel`. Fails unless `tools/bazel` created an empty
# '.skyflake/bazelrc', and the action `PATH` is the same for both builds.

set -euo pipefail

mkdir -p skip_wrapper_test/tools
cp "$RUNFILES_DIR/$WORKSPACE_BAZELRC" skip_wrapper_test/.bazelrc
cp "$RUNFILES_DIR/$WORKSPACE_BUILD" skip_wrapper_test/BUILD.bazel
: > skip_wrapper_test/MODULE.bazel
ln -s "$RUNFILES_DIR/$WRAPPER" skip_wrapper_test/tools/bazel
cd skip_wrapper_test

# `$BIT_BAZEL_BINARY` runs bazelisk. Bazelisk runs `tools/bazel` unless
# 'BAZELISK_SKIP_WRAPPER' is set.
export BAZELISK_SKIP_WRAPPER=true

flags=(--lockfile_mode=off --remote_download_outputs=toplevel)

SKYFLAKE_SKIP_WRAPPER=1 BAZEL_REAL="$BIT_BAZEL_BINARY" \
  tools/bazel build "${flags[@]}" //:path
skipped_path=$(< bazel-bin/path.txt)

if [[ ! -f .skyflake/bazelrc || -s .skyflake/bazelrc ]]; then
  echo "tools/bazel didn't create an empty .skyflake/bazelrc" >&2
  exit 1
fi

"$BIT_BAZEL_BINARY" build "${flags[@]}" //:path
path=$(< bazel-bin/path.txt)

if [[ "$skipped_path" != "$path" ]]; then
  printf 'the action PATH with SKYFLAKE_SKIP_WRAPPER is %q, not %q\n' "$skipped_path" "$path" >&2
  exit 1
fi
