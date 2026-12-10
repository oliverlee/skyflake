#!/usr/bin/env bash
set -euo pipefail

runfiles="$PWD"
bazelisk="$runfiles/$BAZELISK"

cd "$BUILD_WORKSPACE_DIRECTORY"

"$bazelisk" mod deps --lockfile_mode=update > /dev/null
"$bazelisk" run //tools:bazel_wrapper.update

# `--lockfile_mode=error` in each example needs the updated lockfile.
while (($#)); do
  cat "$runfiles/$1" > "$2"
  echo "updated '$2'"
  shift 2
done

# Each example needs to run its `tools/bazel` to possibly set up
# `%workspace%/.skyflake/bazelrc`.
unset BAZELISK_SKIP_WRAPPER

for dir in $BAZEL_WRAPPER_EXAMPLES; do
  (cd "$dir" && "$bazelisk" run //tools:bazel_wrapper.update)
done
