#!/usr/bin/env bash
#
# Builds `//:data` with a nested Bazel and the module '$MODULE', and writes
# the log to '$OUT'. If '$EXPECT' is `build`, appends `data.txt` to the log.

set -euo pipefail

# a `path:` flake can't use a path with a symlink in it, e.g. '/var' on macOS
inputs="$(pwd -P)/inline_flake_inputs"
rm -rf "$inputs"
mkdir -p "$inputs/input" "$inputs/unlocked"

# Commits the files in '$1' to a new git repository, and prints the commit.
commit() {
  git -C "$1" init --quiet
  git -C "$1" add --all
  git -C "$1" \
    -c user.name=skyflake \
    -c user.email=skyflake@example.com \
    -c commit.gpgsign=false \
    commit --quiet --message="$TEST"
  git -C "$1" rev-parse HEAD
}

cp "$EXECUTION_ROOT/$INPUT_FLAKE" "$inputs/input/flake.nix"
echo "$TEST $(date +%s)" > "$inputs/input/timestamp"
input_rev="$(commit "$inputs/input")"

sed "s|{INPUT}|$inputs/input|" "$EXECUTION_ROOT/$UNLOCKED_FLAKE" \
  > "$inputs/unlocked/flake.nix"
unlocked_rev="$(commit "$inputs/unlocked")"

mkdir -p inline_flake_test
cp "$EXECUTION_ROOT/$WORKSPACE_BAZELRC" inline_flake_test/.bazelrc
sed \
  -e "s|{INPUT}|$inputs/input|" \
  -e "s|{INPUT_REV}|$input_rev|" \
  -e "s|{UNLOCKED}|$inputs/unlocked|" \
  -e "s|{UNLOCKED_REV}|$unlocked_rev|" \
  "$EXECUTION_ROOT/$MODULE" > inline_flake_test/MODULE.bazel
cp "$EXECUTION_ROOT/$WORKSPACE_BUILD" inline_flake_test/BUILD.bazel
cd inline_flake_test

"$BIT_BAZEL_BINARY" build \
  --lockfile_mode=off \
  --remote_download_outputs=toplevel \
  //:data \
  2>&1 | tee "$OUT" || [[ "$EXPECT" != build ]]

if [[ "$EXPECT" == build ]]; then
  cat bazel-bin/data.txt >> "$OUT"
fi
