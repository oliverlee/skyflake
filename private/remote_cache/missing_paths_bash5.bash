#!/usr/bin/env bash
#
# Usage: missing_paths.bash <drv>...
#
# A preview of `missing_paths.bash` for bash 5: the same walk, with
# associative arrays, `mapfile` and `wait -n`.

set -euo pipefail

# Concurrent queries of a substituter. Each query is a request for one
# `.narinfo` file.
max_jobs=32

nix() {
  command nix --extra-experimental-features nix-command "$@"
}

# `set -e` ignores a failure of `nix` in `read <<< "$(nix ...)"`, but not in an
# assignment.
setting="$(nix config show substituters)"
read -r -a configured <<< "$setting"
substituters=()
for url in "${configured[@]}"; do
  case "$url" in
    auto | daemon | local | unix://* | local://* | /*) ;;
    *) substituters+=("$url") ;;
  esac
done

declare -A cached=()     # store path -> 1, if a substituter has it
declare -A outputs=()    # derivation -> its outputs, one per line
declare -A references=() # derivation that isn't cached -> its references
declare -A queued=()     # derivation -> 1, once the walk has reached it

# Prints store path $2 if substituter $1 has it. Exits with 2 on an error.
query() {
  local substituter="$1" path="$2" stderr
  # Without `substituters = ''`, `nix path-info` also asks every configured
  # substituter about a path that $substituter doesn't have.
  if stderr="$(nix path-info --option substituters '' --store "$substituter" "$path" 2>&1 > /dev/null)"; then
    echo "$path"
  elif [[ "$stderr" != *"is not valid"* ]]; then
    printf "failed to query '%s' for '%s':\n%s\n" "$substituter" "$path" "$stderr" >&2
    exit 2
  fi
}

# Marks the store paths $@ that a substituter has. Each substituter is asked
# only for the paths that the substituters before it don't have. A
# background job can't set `cached`, so the jobs print the paths to a file.
find_cached() {
  local substituter path jobs failed=0 found
  found="$(mktemp)"
  for substituter in "${substituters[@]}"; do
    jobs=0
    for path in "$@"; do
      [[ -v cached[$path] ]] && continue
      if ((jobs == max_jobs)); then
        wait -n || failed=1
        jobs=$((jobs - 1))
      fi
      query "$substituter" "$path" >> "$found" &
      jobs=$((jobs + 1))
    done
    while ((jobs > 0)); do
      wait -n || failed=1
      jobs=$((jobs - 1))
    done
    while read -r path; do
      cached[$path]=1
    done < "$found"
    : > "$found"
  done
  rm "$found"
  if ((failed)); then
    exit 1
  fi
}

# Walks the build graphs of all derivations together, one level of input
# derivations at a time, so that each derivation is queried once.
frontier=()
for drv in "$@"; do
  if [[ ! -v queued[$drv] ]]; then
    queued[$drv]=1
    frontier+=("$drv")
  fi
done
while ((${#frontier[@]} > 0)); do
  all_outputs=()
  for drv in "${frontier[@]}"; do
    if ! outputs[$drv]="$(nix-store --query --outputs "$drv")"; then
      echo "failed to read the outputs of '$drv'" >&2
      exit 1
    fi
    mapfile -t -O "${#all_outputs[@]}" all_outputs <<< "${outputs[$drv]}"
  done
  find_cached "${all_outputs[@]}"

  next=()
  for drv in "${frontier[@]}"; do
    mapfile -t drv_outputs <<< "${outputs[$drv]}"
    is_cached=1
    for output in "${drv_outputs[@]}"; do
      [[ -v cached[$output] ]] || is_cached=0
    done
    ((is_cached)) && continue
    references[$drv]="$(nix-store --query --references "$drv")"
    mapfile -t drv_references <<< "${references[$drv]}"
    for reference in "${drv_references[@]}"; do
      if [[ "$reference" == *.drv && ! -v queued[$reference] ]]; then
        queued[$reference]=1
        next+=("$reference")
      fi
    done
  done
  frontier=("${next[@]}")
done

# Prints the outputs and input sources of the derivations that aren't cached
# in the build graph of each derivation.
declare -A printed_roots=()
for root in "$@"; do
  [[ -v printed_roots[$root] ]] && continue
  printed_roots[$root]=1
  declare -A printed=()
  queue=("$root")
  for ((i = 0; i < ${#queue[@]}; i++)); do
    drv="${queue[i]}"
    [[ -v references[$drv] ]] || continue
    mapfile -t paths <<< "${outputs[$drv]}"$'\n'"${references[$drv]}"
    for path in "${paths[@]}"; do
      [[ -z "$path" || -v printed[$path] ]] && continue
      printed[$path]=1
      if [[ "$path" == *.drv ]]; then
        queue+=("$path")
      else
        printf '%s %s\n' "$root" "$path"
      fi
    done
  done
  unset printed
done
