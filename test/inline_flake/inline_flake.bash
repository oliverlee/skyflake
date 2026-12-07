#!/usr/bin/env bash
#
# Builds `//:data` with a nested Bazel and the module '$MODULE'. If '$EXPECT' is
# `build`, prints `data.txt`.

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

cp "$RUNFILES_DIR/$INPUT_FLAKE" "$inputs/input/flake.nix"
echo "$TEST $(date +%s)" > "$inputs/input/timestamp"
input_rev="$(commit "$inputs/input")"

sed "s|{INPUT}|$inputs/input|" "$RUNFILES_DIR/$UNLOCKED_FLAKE" \
  > "$inputs/unlocked/flake.nix"
unlocked_rev="$(commit "$inputs/unlocked")"

mkdir -p inline_flake_test
cp "$RUNFILES_DIR/$WORKSPACE_BAZELRC" inline_flake_test/.bazelrc
sed \
  -e "s|{INPUT}|$inputs/input|" \
  -e "s|{INPUT_REV}|$input_rev|" \
  -e "s|{UNLOCKED}|$inputs/unlocked|" \
  -e "s|{UNLOCKED_REV}|$unlocked_rev|" \
  "$RUNFILES_DIR/$MODULE" > inline_flake_test/MODULE.bazel
cp "$RUNFILES_DIR/$WORKSPACE_BUILD" inline_flake_test/BUILD.bazel
cd inline_flake_test

"$BIT_BAZEL_BINARY" build \
  --lockfile_mode=off \
  --remote_download_outputs=toplevel \
  //:data || [[ "$EXPECT" != build ]]

if [[ "$EXPECT" == build ]]; then
  cat bazel-bin/data.txt
fi
