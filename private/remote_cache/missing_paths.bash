#!/usr/bin/env bash
#
# Usage: missing_paths.bash <drv>...
#
# Finds the store paths that a build of each derivation <drv> can't substitute.
# A derivation is cached if a substituter has all of its outputs. Nix
# substitutes a cached derivation and doesn't need its inputs. For each
# derivation in the build graph of <drv> that isn't cached, the script prints a
# `<drv> <store path>` line for each output and input source of that
# derivation. The script doesn't check input sources against the substituters.
#
# The runtime closure of <drv> is a subset of these store paths, because Nix
# records only references to paths that the build was given. The script asks
# only the substituters, not the local store, so its result is the same before
# and after a build of <drv>.
#
# Nix reads settings, e.g. `substituters`, from `NIX_CONFIG` as well as from
# `nix.conf`. The script skips substituters that are the local store, e.g.
# `daemon`.
#
# As this script may run with the `/bin/bash` 3.2 of macOS, it has no
# associative arrays and an empty array is unbound with `set -u`.

set -euo pipefail

# Concurrent queries of a substituter. Each query is a request for one
# `.narinfo` file.
max_jobs=32

nix() {
  command nix --extra-experimental-features nix-command "$@"
}

# Sets of store paths, as empty files named after the base name of each path.
# `outputs/` and `references/` hold the lines of `nix-store --query` for each
# derivation. A derivation has a file in `references/` if it isn't cached.
state="$(mktemp -d)"
trap 'rm -rf "$state"' EXIT
mkdir "$state"/{cached,errors,outputs,printed,queued,references}

# `set -e` ignores a failure of `nix` in `read <<< "$(nix ...)"`, but not in an
# assignment.
setting="$(nix config show substituters)"
read -r -a configured <<< "$setting"
substituters=()
for url in ${configured[@]+"${configured[@]}"}; do
  case "$url" in
    auto | daemon | local | unix://* | local://* | /*) ;;
    *) substituters+=("$url") ;;
  esac
done

# Marks store path $2 as cached if substituter $1 has it.
query() {
  local substituter="$1" path="$2" stderr
  # Without `substituters = ''`, `nix path-info` also asks every configured
  # substituter about a path that $substituter doesn't have. Nix remembers
  # that a cache has a path for 30 days. A cache may have deleted the path
  # since, and other machines then can't fetch it.
  if stderr="$(nix path-info \
    --option substituters '' \
    --option narinfo-cache-positive-ttl 0 \
    --store "$substituter" "$path" 2>&1 > /dev/null)"; then
    : > "$state/cached/${path##*/}"
  elif [[ "$stderr" != *"is not valid"* ]]; then
    printf "failed to query '%s' for '%s':\n%s\n" "$substituter" "$path" "$stderr" \
      > "$state/errors/${path##*/}"
  fi
}

# Marks the store paths $@ that a substituter has. Each substituter is asked
# only for the paths that the substituters before it don't have.
find_cached() {
  local substituter path jobs error failed=0
  for substituter in ${substituters[@]+"${substituters[@]}"}; do
    jobs=0
    for path in "$@"; do
      if [[ ! -e "$state/cached/${path##*/}" ]]; then
        query "$substituter" "$path" &
        jobs=$((jobs + 1))
        if ((jobs == max_jobs)); then
          wait
          jobs=0
        fi
      fi
    done
    wait
  done
  for error in "$state"/errors/*; do
    if [[ -e "$error" ]]; then
      echo "$(< "$error")" >&2
      failed=1
    fi
  done
  if ((failed)); then
    exit 1
  fi
}

# Walks the build graphs of all derivations together, one level of input
# derivations at a time, so that each derivation is queried once.
frontier=()
for drv in "$@"; do
  if [[ ! -e "$state/queued/${drv##*/}" ]]; then
    : > "$state/queued/${drv##*/}"
    frontier+=("$drv")
  fi
done
while ((${#frontier[@]} > 0)); do
  outputs=()
  for drv in "${frontier[@]}"; do
    file="$state/outputs/${drv##*/}"
    if ! nix-store --query --outputs "$drv" > "$file"; then
      echo "failed to read the outputs of '$drv'" >&2
      exit 1
    fi
    while read -r output; do
      outputs+=("$output")
    done < "$file"
  done
  find_cached "${outputs[@]}"

  next=()
  for drv in "${frontier[@]}"; do
    cached=1
    while read -r output; do
      if [[ ! -e "$state/cached/${output##*/}" ]]; then
        cached=0
      fi
    done < "$state/outputs/${drv##*/}"
    if ((cached)); then
      continue
    fi
    file="$state/references/${drv##*/}"
    nix-store --query --references "$drv" > "$file"
    while read -r reference; do
      if [[ "$reference" == *.drv && ! -e "$state/queued/${reference##*/}" ]]; then
        : > "$state/queued/${reference##*/}"
        next+=("$reference")
      fi
    done < "$file"
  done
  frontier=(${next[@]+"${next[@]}"})
done

# Prints the outputs and input sources of the derivations that aren't cached
# in the build graph of each derivation.
for root in "$@"; do
  printed="$state/printed/${root##*/}"
  if [[ -e "$printed" ]]; then
    continue
  fi
  mkdir "$printed"
  queue=("$root")
  i=0
  while ((i < ${#queue[@]})); do
    drv="${queue[i]}"
    i=$((i + 1))
    if [[ ! -e "$state/references/${drv##*/}" ]]; then
      continue
    fi
    for file in "$state"/{outputs,references}/"${drv##*/}"; do
      while read -r path; do
        if [[ ! -e "$printed/${path##*/}" ]]; then
          : > "$printed/${path##*/}"
          if [[ "$path" == *.drv ]]; then
            queue+=("$path")
          else
            printf '%s %s\n' "$root" "$path"
          fi
        fi
      done < "$file"
    done
  done
done
