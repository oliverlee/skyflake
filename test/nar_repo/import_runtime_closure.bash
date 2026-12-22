#!/usr/bin/env bash
# Import the paths of the tool's runtime closure that are missing locally from
# NAR repositories in this output base. The data stays in the store, so its
# NAR repository must stay unfetched.
set -euo pipefail

fixture_inputs="$RUNFILES_DIR"
source "$fixture_inputs/$SETUP"
trap cleanup_import EXIT

"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  "${narinfo_labels[tool]}" \
  "${narinfo_labels[library]}"
delete_packages_and_derivers_from_store tool library generator

# Without substituters, a normal Nix fetch fails, and
# SKYFLAKE_REQUIRE_CACHE_FETCH disables builds. Only an import from the NAR
# repositories can restore the tool.
export NIX_CONFIG="${NIX_CONFIG:-}
substituters =
extra-substituters =
"
"$BIT_BAZEL_BINARY" build \
  "${import_test_options[@]}" \
  --repo_env=SKYFLAKE_VERBOSE=1 \
  --repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1 \
  @test__tool//:result 2>&1 | tee build.log
grep --quiet --fixed-strings "fetched '${store_paths[tool]}'" build.log

# Querying the data's .narinfo directly would fetch the repository under test.
output_base="$("$BIT_BAZEL_BINARY" info output_base)"
index="$output_base/$("$BIT_BAZEL_BINARY" cquery \
  "${import_test_options[@]}" \
  --output=files @skyflake_nar_index//:nars.txt)"
tool_label="$(indexed_nar_label "$index" "${store_paths[tool]}")"
data_label="$(indexed_nar_label "$index" "${store_paths[data]}")"
# Check the directory lookup against the tool's known repository first.
if [[ ! -d "$(nar_repo_directory "$output_base" "$tool_label")" ]]; then
  echo "found no NAR repository for $tool_label" >&2
  exit 1
fi
if [[ -d "$(nar_repo_directory "$output_base" "$data_label")" ]]; then
  echo "the data is in the store, but Bazel fetched $data_label" >&2
  exit 1
fi

# `--requisites` of an output path lists its runtime closure: the tool, the
# library and the data, but not the build-only generator.
runtime_closure="$(nix-store --query --requisites "${store_paths[tool]}" | sort)"
expected="$(printf '%s\n' "${store_paths[tool]}" "${store_paths[library]}" "${store_paths[data]}" | sort)"
if [[ "$runtime_closure" != "$expected" ]]; then
  printf 'expected runtime closure:\n%s\nactual:\n%s\n' "$expected" "$runtime_closure" >&2
  exit 1
fi

result="$(
  "$BIT_BAZEL_BINARY" cquery \
    "${import_test_options[@]}" \
    --output=files \
    @test__tool//:result
)"
# The tool file contains the library's full store path.
grep --quiet --fixed-strings --line-regexp "${store_paths[library]}" "$output_base/$result"
