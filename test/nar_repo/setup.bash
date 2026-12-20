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

# Nix only lets cleanup delete a path after deleting its referrers.
runtime_packages=(tool library data)
packages=("${runtime_packages[@]}" generator)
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
