#!/usr/bin/env bash
#
# Usage: missing_paths.bash <drv>...
#
# A preview of `missing_paths.bash` that asks the substituters with one dry
# run per level of the walk instead of one `nix path-info` per output. The
# dry run plans for an empty chroot store, so the local store doesn't count.
#
# As this script may run with the `/bin/bash` 3.2 of macOS, it has no
# associative arrays and an empty array is unbound with `set -u`.

set -euo pipefail

# Concurrent `nix` and `nix-store` processes.
max_jobs=32

nix() {
  command nix --extra-experimental-features nix-command "$@"
}

# Sets of store paths, as empty files named after the base name of each path.
# `outputs/` and `references/` hold the lines of `nix-store --query` for each
# derivation. A derivation has a file in `references/` if it isn't cached.
# Nix rejects a chroot store whose path has a symlink in it, e.g. `/var` on
# macOS.
state="$(mktemp -d)"
trap 'rm -rf "$state"' EXIT
state="$(cd "$state" && pwd -P)"
mkdir "$state"/{missing,outputs,printed,queued,references}

# Runs "$@" in the background, at most `max_jobs` at once.
pids=()
spawn() {
  if ((${#pids[@]} == max_jobs)); then
    wait_jobs
  fi
  "$@" &
  pids+=($!)
}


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

# The dry run only warns about a substituter that it can't open, and then
# counts its paths as missing. `nix store info` fails instead. It prints the
# store URL on stderr.
check_substituter() {
  local stderr
  if ! stderr="$(nix store info --store "$1" 2>&1 > /dev/null)"; then
    echo "$stderr" >&2
    return 1
  fi
}

for url in ${substituters[@]+"${substituters[@]}"}; do
  spawn check_substituter "$url"
done
wait_jobs

read_outputs() {
  nix-store --query --outputs "$1" > "$state/outputs/${1##*/}"
}

read_references() {
  nix-store --query --references "$1" > "$state/references/${1##*/}"
}

# Marks the store paths $@ that no substituter has. With `fallback = false`, a
# failed query of an open substituter fails the dry run. Nix remembers that a
# cache has a path for 30 days. A cache may have deleted the path since, and
# other machines then can't fetch it.
find_missing() {
  local plan="$state/plan" line in_list=0
  if ! nix-store \
    --store "local?root=$state/store" \
    --option substituters "${substituters[*]-}" \
    --option fallback false \
    --option gc-reserved-space 0 \
    --option narinfo-cache-positive-ttl 0 \
    --realise --dry-run "$@" 2> "$plan"; then
    cat "$plan" >&2
    exit 1
  fi
  while IFS= read -r line; do
    case "$line" in
      "don't know how to build these paths"*) in_list=1 ;;
      "  "*)
        if ((in_list)); then
          : > "$state/missing/${line##*/}"
        fi
        ;;
      *) in_list=0 ;;
    esac
  done < "$plan"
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
  for drv in "${frontier[@]}"; do
    spawn read_outputs "$drv"
  done
  wait_jobs
  outputs=()
  for drv in "${frontier[@]}"; do
    while read -r output; do
      outputs+=("$output")
    done < "$state/outputs/${drv##*/}"
  done
  find_missing "${outputs[@]}"

  uncached=()
  for drv in "${frontier[@]}"; do
    while read -r output; do
      if [[ -e "$state/missing/${output##*/}" ]]; then
        uncached+=("$drv")
        break
      fi
    done < "$state/outputs/${drv##*/}"
  done
  for drv in ${uncached[@]+"${uncached[@]}"}; do
    spawn read_references "$drv"
  done
  wait_jobs

  next=()
  for drv in ${uncached[@]+"${uncached[@]}"}; do
    while read -r reference; do
      if [[ "$reference" == *.drv && ! -e "$state/queued/${reference##*/}" ]]; then
        : > "$state/queued/${reference##*/}"
        next+=("$reference")
      fi
    done < "$state/references/${drv##*/}"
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
