#!/usr/bin/env bash
# Check that requesting the tool's NAR restores its missing store path.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"

tool="${store_paths[tool]}"
"$BIT_BAZEL_BINARY" build --lockfile_mode=off @skyflake_nar_index//:build_info.json

# Indexing leaves the tool's build instructions (a .drv file) in the store.
# --valid-derivers finds that file by its output path, even though the tool
# hasn't been built. Delete it so the NAR rule must evaluate the flake again.
# https://nix.dev/manual/nix/2.32/command-ref/nix-store/query
# https://nix.dev/manual/nix/2.32/command-ref/new-cli/nix3-store-delete
nix store delete "$(nix-store --query --valid-derivers "$tool")"

# --print-invalid prints the tool's path only if it is missing.
invalid="$(nix-store --check-validity --print-invalid "$tool")"
if [[ "$invalid" != "$tool" ]]; then
  echo "expected $tool to be missing before fetching its NAR" >&2
  exit 1
fi

hash="$(store_path_hash "$tool")"
"$BIT_BAZEL_BINARY" build --lockfile_mode=off "@skyflake_nar__$hash//:$hash.narinfo"
nix-store --check-validity "$tool"
