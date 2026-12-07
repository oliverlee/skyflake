# Reads the `bazel_wrapper` record in `MODULE.bazel.lock`: the NAR hash of the
# flake and the store paths of its packages for each system. Bazel 8.5 and later
# store it as a fact; earlier versions store it as JSON in the `record`
# attribute of `skyflake_bazel_wrapper`.
#
# Returns `<system>;<store-path(package)>`. Without a record, the store path is
# empty.
{
  flakeDir,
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
  hash =
    (builtins.fetchTree {
      type = "path";
      path = flakeDir;
    }).narHash;
  matches = record: record.hash == hash;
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
builtins.concatStringsSep ";" [
  system
  (record.store_paths.${system}.${package}.out or "")
]
