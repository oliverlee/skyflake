#!/usr/bin/env bash
#
# Runs '$RUNNER' in the directory '$EXAMPLE_DIR', by default the root, of the
# archive of the working tree in '$ARCHIVE', like a release archive. The archive
# is extracted to a directory in the output base of the outer Bazel. The output
# base of the inner Bazel is in the same directory and persists across runs.

set -euo pipefail

# one directory per test, which may run at the same time
dir="$BAZEL_OUTPUT_BASE/inner_bazel/$NAME"

# In a test, the paths are relative to the runfiles directory. In an action,
# they're relative to the execution root.
if [[ -n "${RUNFILES_DIR:-}" ]]; then
  archive="$RUNFILES_DIR/$ARCHIVE"
  runner="$RUNFILES_DIR/$RUNNER"
else
  export EXECUTION_ROOT="$PWD"
  archive="$PWD/$ARCHIVE"
  runner="$PWD/$RUNNER"
  export BIT_BAZEL_BINARY="$PWD/$BIT_BAZEL_BINARY"
  export OUT="$PWD/$OUT"
fi

rm -rf "$dir/src"
mkdir -p "$dir/src"
tar -x -f "$archive" -C "$dir/src"
cd "$dir/src/${EXAMPLE_DIR:-.}"

# ignored by git; flags for every inner invocation
cat > user.bazelrc <<EOF
try-import $BAZEL_WORKSPACE_ROOT/user.bazelrc
common --color=yes
common --curses=no
common:remote-cache-write --bes_upload_mode=wait_for_upload_complete
EOF

# the lockfile of this Bazel version, e.g. with the store paths of the flakes
if [[ -n "${LOCKFILE:-}" && "$LOCKFILE" != MODULE.bazel.lock ]]; then
  cp "$LOCKFILE" MODULE.bazel.lock
fi

# `inject_repo` requires Bazel 7.4.
if [[ -n "${REMOVE_INJECT_REPO:-}" ]]; then
  sed -i.bak '/^inject_repo(/d' MODULE.bazel
  rm MODULE.bazel.bak
fi

# the default of bazelisk, instead of the runfiles directory
if [[ "$OSTYPE" == darwin* ]]; then
  export BAZELISK_HOME="$HOME/Library/Caches/bazelisk"
else
  export BAZELISK_HOME="${XDG_CACHE_HOME:-$HOME/.cache}/bazelisk"
fi

# Inside a test, Bazel defaults the output user root, with the install base and
# the repository cache, to '$TEST_TMPDIR', which Bazel clears between runs. The
# Bazel wrapper in '$BIT_BAZEL_BINARY' reads 'BIT_STARTUP_OPTIONS'.
export BIT_STARTUP_OPTIONS="\
  --output_user_root=$BAZEL_OUTPUT_BASE/inner_bazel/output_user_root \
  --output_base=$dir/output_base \
  ${BAZEL_STARTUP_OPTS:-}"

# If '$OUTPUT_CONTAINS' is set, the test fails unless that string is in stdout
# or stderr of the runner.
log="$dir/runner.log"
"$runner" "$@" 2>&1 | tee "$log"
if [[ -n "${OUTPUT_CONTAINS:-}" && "$(< "$log")" != *"$OUTPUT_CONTAINS"* ]]; then
  printf '\nthe output of the runner does not contain:\n\n  %s\n' "$OUTPUT_CONTAINS" >&2
  exit 1
fi
