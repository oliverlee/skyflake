# Returns the system, and the store path of `package` encoded in
# `MODULE.bazel.lock`. Bazel 8.5 and later record the fetch
# paths as facts; earlier versions record them as JSON in the `fetch_paths`
# attribute of the repository of the extension.
{
  flakeDir,
  lockfile,
  package,
}:
let
  inherit (builtins)
    attrNames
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
  lock = if pathExists lockfile then fromJSON (readFile lockfile) else { };

  isWrapper = key: builtins.match ".*//extensions:bazel_wrapper\\.bzl%bazel_wrapper" key != null;
  wrapperValues = set: map (key: set.${key}) (filter isWrapper (attrNames set));

  fromFacts = map (entry: entry.${hash} or null) (wrapperValues (lock.facts or { }));
  fromSpecs = map (
    extension:
    let
      fetchPaths = fromJSON (
        extension.general.generatedRepoSpecs.skyflake_bazel_wrapper.attributes.fetch_paths or "null"
      );
    in
    if fetchPaths != null && fetchPaths.hash == hash then fetchPaths else null
  ) (wrapperValues (lock.moduleExtensions or { }));
  candidates = if fromFacts != [ ] then fromFacts else fromSpecs;

  paths = map (
    fetchPaths: if fetchPaths == null then { } else fetchPaths.store_paths.${system} or { }
  ) candidates;
  systemPaths =
    if paths == [ ] then
      { }
    else
      head (
        (
          if length paths > 1 then
            builtins.trace "warning: ${lockfile} has more than one entry of the bazel_wrapper extension. This should never happen. Please report it at https://github.com/oliverlee/skyflake/issues. Using the first entry."
          else
            (x: x)
        )
          paths
      );
in
builtins.concatStringsSep ";" [
  system
  (systemPaths.${package}.out or "")
]
