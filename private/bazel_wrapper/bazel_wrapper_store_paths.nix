# Finds the `bazel_wrapper` snapshot for this wrapper in `lockfile`. Bazel 8.5
# and later store snapshots as facts; older versions store them in the
# `snapshot` attribute of the generated `skyflake_bazel_wrapper` repository.
#
# Arguments:
#   flakePath: Path to the regular flake directory, or empty for an inline flake.
#   lockfile: Path to `MODULE.bazel.lock`.
#   package: Package name to look up in the snapshot.
#
# Returns an attribute set that `nix eval --write-to` writes as files:
#
#   system: The current system, e.g. `aarch64-darwin`.
#   store_path: The `out` store path for `package` on `system`, or empty if no
#     matching snapshot has that package output.
#   flake: Map of generated inline-flake file names to contents; empty for a
#     regular flake.
#
# A regular flake's snapshot is ignored if its NAR hash is stale. This leaves
# `store_path` empty, so the wrapper builds from the current flake instead.
# An inline flake has no source directory for that fallback. If its snapshot is
# missing, this function throws and tells the user to update the lockfile.
{
  flakePath,
  lockfile,
  package,
}:
let
  inherit (builtins)
    attrNames
    attrValues
    concatMap
    filter
    fromJSON
    head
    length
    pathExists
    readFile
    ;
  system = builtins.currentSystem;
  inlineFlake = flakePath == "";

  # The hash catches a stale `flake` snapshot: after an edit to the flake,
  # 'MODULE.bazel.lock' has the old snapshot until Bazel updates the lockfile,
  # and `tools/bazel` builds from the flake instead. An inline flake is written
  # from its snapshot, so `matches` accepts the snapshot without a hash.
  # `--lockfile_mode=error` catches a snapshot that's stale against
  # 'MODULE.bazel'.
  hash =
    (builtins.fetchTree {
      type = "path";
      path = flakePath;
    }).narHash;
  matches = snapshot: inlineFlake || snapshot.hash == hash;
  lock = if pathExists lockfile then fromJSON (readFile lockfile) else { };

  isWrapper = key: builtins.match ".*//extensions:bazel_wrapper\\.bzl%bazel_wrapper" key != null;
  wrapperValues = set: map (key: set.${key}) (filter isWrapper (attrNames set));

  fromFacts = filter matches (concatMap attrValues (wrapperValues (lock.facts or { })));
  fromSpecs = filter (snapshot: snapshot != null && matches snapshot) (
    map (
      extension:
      let
        attributes = extension.general.generatedRepoSpecs.skyflake_bazel_wrapper.attributes or { };
      in
      fromJSON (attributes.snapshot or "null")
    ) (wrapperValues (lock.moduleExtensions or { }))
  );
  candidates = if fromFacts != [ ] then fromFacts else fromSpecs;

  snapshot =
    if candidates == [ ] then
      { }
    else
      head (
        (
          if length candidates > 1 then
            builtins.trace (
              "warning: ${lockfile} has more than one snapshot of the "
              + "bazel_wrapper extension but this should never happen. "
              + "Please report it at "
              + "https://github.com/oliverlee/skyflake/issues. "
              + "\nContinuing with the first snapshot."
            )
          else
            (x: x)
        )
          candidates
      );
in
if inlineFlake && candidates == [ ] then
  throw ''
    '${lockfile}' has no 'bazel_wrapper' snapshot. Create it with:

      SKYFLAKE_SKIP_WRAPPER=1 bazelisk mod deps --lockfile_mode=update
  ''
else
  {
    inherit system;
    store_path = snapshot.store_paths.${system}.${package}.out or "";
    flake = snapshot.generated_files or { };
  }
