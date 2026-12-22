# Creates the fixture workspace and imports the Bazel repositories named
# after its Nix store paths. Source this with fixture_inputs set to the
# execution root (action) or runfiles directory (test).
mkdir -p nar_repo_test/flake
cp "$fixture_inputs/$WORKSPACE_BAZELRC" nar_repo_test/.bazelrc
cp "$fixture_inputs/$FLAKE" nar_repo_test/flake/flake.nix
echo "$NAME $(date +%s)" > nar_repo_test/flake/salt
touch nar_repo_test/BUILD.bazel
cd nar_repo_test

# e.g. `store_path_hash /nix/store/abc-tool` prints `abc`
store_path_hash() {
  local name="${1##*/}"
  printf %s "${name%%-*}"
}

# Read the canonical label from nars.txt without resolving the NAR repository.
indexed_nar_label() {
  local index="$1" path="$2" hash label
  hash="$(store_path_hash "$path")"
  label="$(sed -n "s/^$hash //p" "$index")"
  if [[ "$label" != @@* ]]; then
    echo "expected a canonical NAR label for $path in $index" >&2
    return 1
  fi
  printf '%s\n' "$label"
}

# Locate a repository by its canonical label without asking Bazel to fetch it.
nar_repo_directory() {
  local output_base="$1" repository="${2#@@}"
  printf '%s/external/%s\n' "$output_base" "${repository%%//*}"
}

# Nix only lets cleanup delete a path after deleting its referrers, so list
# the tool before the library and the library before the data.
tool_runtime_packages=(tool library data)
packages=("${tool_runtime_packages[@]}" generator)
system="$(nix eval --impure --raw --expr builtins.currentSystem)"
declare -A store_paths
repos=()
for package in "${packages[@]}"; do
  store_paths[$package]="$(nix eval --raw "path:$PWD/flake#packages.$system.$package.outPath")"
  repos+=("\"skyflake_nar__$(store_path_hash "${store_paths[$package]}")\"")
done

module="$(< "$fixture_inputs/$MODULE")"
printf '%s\n' "${module//\{NAR_REPOS\}/$(IFS=,; echo "${repos[*]}")}" > MODULE.bazel

delete_packages() {
  local package
  for package in "${packages[@]}"; do
    if nix path-info "${store_paths[$package]}" > /dev/null 2>&1; then
      nix store delete "${store_paths[$package]}"
    fi
  done
}
trap delete_packages EXIT

# Options for the import tests' Bazel commands. Disable the project's and user's
# Bazel caches (disk, repository contents and remote): each run creates new
# store paths, and the remote cache test sets up its own HTTP cache.
import_test_options=(
  --lockfile_mode=off
  --color=no
  --curses=no
  --disk_cache=
  --repo_contents_cache=
  --remote_cache=
  --repo_env=NIX_CONFIG
)

# Package out links are GC roots. Drop them before deleting the store paths.
cleanup_import() {
  "$BIT_BAZEL_BINARY" clean --expunge
  delete_packages
}

# Building a package's label fetches its NAR repository.
declare -A narinfo_labels
for package in "${tool_runtime_packages[@]}"; do
  hash="$(store_path_hash "${store_paths[$package]}")"
  narinfo_labels[$package]="@skyflake_nar__$hash//:$hash.narinfo"
done

# Deletes the packages named in the arguments. Delete the derivations too, so
# Nix can't rebuild a package from a deriver left in the store.
delete_packages_and_derivers_from_store() {
  local package
  local -a paths=() derivers=()
  for package in "$@"; do
    paths+=("${store_paths[$package]}")
    derivers+=("$(nix-store --query --valid-derivers "${store_paths[$package]}")")
  done
  nix store delete "${paths[@]}" "${derivers[@]}"
}

# Querying a .narinfo directly would fetch the repository under test.
nar_repo_fetched() {
  local store_path="$1" output_base nar_index label
  # A lookup failure must fail the test even in an `if` condition.
  output_base="$("$BIT_BAZEL_BINARY" info output_base)" || exit 1
  nar_index="$output_base/$("$BIT_BAZEL_BINARY" cquery \
    "${import_test_options[@]}" \
    --output=files \
    @skyflake_nar_index//:nars.txt)" || exit 1
  label="$(indexed_nar_label "$nar_index" "$store_path")" || exit 1
  [[ -d "$(nar_repo_directory "$output_base" "$label")" ]]
}
