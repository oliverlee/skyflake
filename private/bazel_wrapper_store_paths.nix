# Reads the `bazel_wrapper` record in `MODULE.bazel.lock`: the NAR hash of the
# flake, the store paths of its packages for each system, and the generated
# files of an inline flake. Bazel 8.5 and later store it as a fact; earlier
# versions store it as JSON in the `record` attribute of
# `skyflake_bazel_wrapper`.
#
# Returns the files for `nix eval --write-to`:
#
#   system: e.g. `aarch64-darwin`
#   store_path: the store path of `package` for `system`, e.g.
#     `/nix/store/111-env`. Empty without a record.
#   flake: `{file-name: content}` of an inline flake, e.g.
#     `{ "flake.nix" = "{ inputs = ..."; ... }`. Empty for a `flake` record.
#
# Without a record, an inline flake throws: it has no generated files to build
# from.
{
  flakeDir,
  lockfile,
  package,
  inlineFlake,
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

  # The hash catches a stale `flake` record: after an edit to the flake,
  # 'MODULE.bazel.lock' has the old record until Bazel updates the lockfile,
  # and `tools/bazel` builds from the flake instead. An inline flake is written
  # from its record, so `matches` accepts the record without a hash.
  # `--lockfile_mode=error` catches a record that's stale against
  # 'MODULE.bazel'.
  hash =
    (builtins.fetchTree {
      type = "path";
      path = flakeDir;
    }).narHash;
  matches = record: inlineFlake || record.hash == hash;
  lock = if pathExists lockfile then fromJSON (readFile lockfile) else { };

  isWrapper = key: builtins.match ".*//extensions:bazel_wrapper\\.bzl%bazel_wrapper" key != null;
  wrapperValues = set: map (key: set.${key}) (filter isWrapper (attrNames set));

  fromFacts = filter matches (concatMap attrValues (wrapperValues (lock.facts or { })));
  fromSpecs = filter (record: record != null && matches record) (
    map (
      extension:
      fromJSON (extension.general.generatedRepoSpecs.skyflake_bazel_wrapper.attributes.record or "null")
    ) (wrapperValues (lock.moduleExtensions or { }))
  );
  candidates = if fromFacts != [ ] then fromFacts else fromSpecs;

  record =
    if candidates == [ ] then
      { }
    else
      head (
        (
          if length candidates > 1 then
            builtins.trace "warning: ${lockfile} has more than one record of the bazel_wrapper extension. This should never happen. Please report it at https://github.com/oliverlee/skyflake/issues. Using the first record."
          else
            (x: x)
        )
          candidates
      );
in
if inlineFlake && candidates == [ ] then
  throw ''
    ${lockfile} has no bazel_wrapper record. Create it with:

      SKYFLAKE_SKIP_WRAPPER=1 bazelisk mod deps --lockfile_mode=update
  ''
else
  {
    inherit system;
    store_path = record.store_paths.${system}.${package}.out or "";
    flake = record.generated_files or { };
  }
