#!/usr/bin/env bash
# Import the tool from NAR repositories that Bazel downloads from a remote
# cache into an empty output base.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"
export BIT_STARTUP_OPTIONS="$BIT_STARTUP_OPTIONS --experimental_remote_repo_contents_cache"

# macOS limits a Unix socket path to about 104 bytes, and the test directory
# can be longer, so put the socket in a short directory under /tmp.
socket_dir="$(mktemp --directory /tmp/skyflake.XXXXXXXX)"
socket="$socket_dir/cache.sock"
# https://github.com/buchgr/bazel-remote#usage
# A socket instead of TCP ports lets the tests for several Bazel versions run
# at the same time.
"$RUNFILES_DIR/$BAZEL_REMOTE" \
  --dir="$TEST_TMPDIR/cache" \
  --max_size=1 \
  --http_address="unix://$socket" \
  --grpc_address=none \
  > cache.log 2>&1 &
cache_pid=$!

cleanup_remote() {
  kill "$cache_pid" || true
  wait "$cache_pid" || true
  rm -f "$socket"
  rmdir "$socket_dir"
  cleanup_import
}
trap cleanup_remote EXIT

# Wait up to 3 seconds (60 checks, 50 ms apart) for bazel-remote to create
# its socket. Stop waiting early if bazel-remote exits.
for _ in {1..60}; do
  [[ -S "$socket" ]] && break
  kill -0 "$cache_pid" || break
  sleep 0.05
done
if [[ ! -S "$socket" ]]; then
  cat cache.log >&2
  exit 1
fi

"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  --remote_cache=http://localhost \
  --remote_proxy="unix:$socket" \
  --remote_upload_local_results=true \
  --remote_cache_async=false \
  "${narinfo_labels[@]}"

delete_packages_and_derivers_from_store "${packages[@]}"
# Delete the output base and its NAR repositories.
"$BIT_BAZEL_BINARY" clean --expunge

# Without substituters, Nix can't fetch the tool, and
# SKYFLAKE_REQUIRE_CACHE_FETCH disables builds. The output base has no NAR
# repositories, so the build succeeds only if Bazel downloads them from the
# test's cache.
export NIX_CONFIG="${NIX_CONFIG:-}
substituters =
extra-substituters =
"
"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  --remote_cache=http://localhost \
  --remote_proxy="unix:$socket" \
  --remote_upload_local_results=false \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1 \
  @test__tool//:result
nix-store --check-validity "${store_paths[tool]}" "${store_paths[library]}" "${store_paths[data]}"
