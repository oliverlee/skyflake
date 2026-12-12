#!/usr/bin/env bash
#
# Report the output paths and input sources needed to build derivations whose
# outputs cannot be fetched from substituters.
#
# For each root derivation, collect its transitive build-time dependencies
# and the expected outputs of all derivations in that closure.
#
# Nix is then asked which of those paths can be obtained from the configured
# substituters. Missing paths are reported against each root derivation that
# requires them.
#
# Each output has the form:
#   <root-derivation> <store-path>
#
# A derivation is *cached* if every one of its outputs is available from at
# least one substituter. For all *uncached* derivations, this script prints
# all its outputs and input sources.
#
# This script is defined to be usable on macOS with `/bin/bash` 3.2 and requires
# the following on PATH:
# nix (and nix-store in the same directory)
# mktemp
# mkdir
# rm
#
# Substituters should uphold store invariants, but since they may not,
# https://github.com/NixOS/nix/issues/12610

set -euo pipefail

# ensure we count bytes with ${#path}
export LC_ALL=C
readonly max_batch_bytes=32768

# max concurrent `nix` and `nix-store` processes
readonly max_nix_jobs=32

readonly nix_path=$(command -v nix)
readonly nix_store_path="${nix_path%/*}/nix-store"

if [[ ! -x "$nix_store_path" ]]; then
  echo "ERROR: unable to use 'nix-store'" >&2
  exit 1
fi

pids=()

# wait for the jobs of `spawn` and exit if one of them failed
wait_jobs() {
  local pid failed=0
  for pid in ${pids[@]+"${pids[@]}"}; do
    wait "$pid" || failed=1
  done
  pids=()
  if ((failed)); then
    echo "ERROR: background 'nix' process failed" >&2
    exit 1
  fi
}

# run "$@" in the background
spawn() {
  if ((${#pids[@]} == max_nix_jobs)); then
    wait_jobs
  fi
  "$@" &
  pids+=($!)
}

nix() {
  "$nix_path" --extra-experimental-features nix-command "$@"
}

setting="$(nix config show substituters)"
read -r -a configured <<< "$setting"
substituters=()
for url in ${configured[@]+"${configured[@]}"}; do
  case "$url" in
    auto | daemon | local | unix://* | local://* | /*) ;;
    *) substituters+=("$url") ;;
  esac
done

check_substituter() {
  local stderr
  if ! stderr="$(nix store info --store "$1" 2>&1 > /dev/null)"; then
    printf "%s\n" "$stderr" >&2
    return 1
  fi
}

for url in ${substituters[@]+"${substituters[@]}"}; do
  spawn check_substituter "$url"
done
wait_jobs

# State is represented by empty files named after store-path basenames
#
# - missing/: paths reported as unavailable by the substituter check
# - outputs/: output paths of each queried derivation
# - references/: references of derivations requiring further investigation
# - queued/: derivations already scheduled for examination
# - printed/: paths already included in each root's report
state="$(mktemp -d)"
trap 'rm -rf "$state"' EXIT
state="$(cd "$state" && pwd -P)"
mkdir "$state"/{missing,outputs,outputs-queued,path-sets,plans,printed,requisites,store}

# https://nix.dev/manual/nix/latest/command-ref/nix-store/query
record_outputs() {
  local drv="$1"
  "$nix_store_path" --query --outputs "$drv" > "$state/outputs/${drv##*/}"
}
record_references() {
  local drv="$1"
  "$nix_store_path" --query --references "$drv" > "$state/requisites/${drv##*/}"
}

# schedule an output query unless this derivation has already been queried
queue_outputs() {
  local drv="$1"
  if [[ ! -e "$state/outputs-queued/${drv##*/}" ]]; then
    : > "$state/outputs-queued/${drv##*/}"
    spawn record_outputs "$drv"
  fi
}

# https://nix.dev/manual/nix/2.36/command-ref/nix-store/realise.html
record_missing_batch() {
  local line plan path missing=0

  if (($# == 0)); then
    return
  fi

  if ! "$nix_store_path" \
    --store "local?root=$state/store" \
    --option substituters "${substituters[*]-}" \
    --option fallback false \
    --option gc-reserved-space 0 \
    --option narinfo-cache-positive-ttl 0 \
    --option narinfo-cache-negative-ttl 0 \
    --realise --dry-run "$@" 2> "$plan"; then
    while IFS= read -r line; do
      printf "%s\n" "$line" >&2
    done < "$plan"
    exit 1
  fi
  while IFS= read -r line; do
    case "$line" in
      "don't know how to build these paths"*) missing=1 ;;
      "  /"*)
        if ((missing)); then
          path="${line#  }"
          printf "%s\n" "$path"> "$state/missing/${path##*/}"
        fi
        ;;
      *) missing=0;;
    esac
  done < "$plan"
}

# keep each nix-store invocations below a conservative argument-size limit
record_missing() {
  local batch_bytes=0
  local path path_bytes
  local batch=()

  for path in "$@"; do
    path_bytes=${#path}

    if ((${#batch[@]} > 0 &&
         batch_bytes + path_bytes + 1 > max_batch_bytes)); then
      record_missing_batch "${batch[@]}"
      batch=()
      batch_bytes=0
    fi

    batch+=("$path")
    batch_bytes=$((batch_bytes + path_bytes + 1))
  done

  if ((${#batch[@]} > 0)); then
    record_missing_batch "${batch[@]}"
  fi
}

enqueue() {
  drv="$1"
  if [[ ! -e "$state/queued/${drv##*/}" ]]; then
    : > "$state/queued/${drv##*/}"
    next+=("$drv")
  fi
}

next=()
sources=()
for root in "$@"; do
  enqueue "$root"
done

while ((${#next[@]} > 0)); do
  frontier=("${next[@]}")
  next=()

  for drv in "${frontier[@]}"; do
    spawn record_outputs "$drv"
  done
  wait_jobs

  outputs=()
  for drv in "${frontier[@]}"; do
    while read -r output; do
      outputs+=("$output")
    done < "$state/outputs/${drv##*/}"
  done
  spawn record_missing ${outputs[@]+"${outputs[@]}"}
  wait_jobs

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
    spawn record_references "$drv"
  done
  wait_jobs

  for drv in ${uncached[@]+"${uncached[@]}"}; do
    while read -r reference; do
      case "$reference" in
        *.drv) enqueue "$reference" ;;
        *) sources+=("$reference") ;;
      esac
    done < "$state/references/${drv##*/}"
  done
done

record_missing ${sources[@]+"${sources[@]}"}

for root in "$@"; do
  missing="$state/missing/${root##*/}"
  [[ -d "$missing" ]] || continue
  for file in "$missing"/*; do
    [[ -f "$file" ]] || continue
    path=$(<"$file")
    printf "%s %s\n" "$root" "$path"
  done
done
