# Computes the NAR hash of a flake directory and the store paths of its package
# outputs for each system.
let
  # Returns Nix's NAR hash for `path`, which identifies a `path:` flake.
  narHash =
    path:
    (builtins.fetchTree {
      type = "path";
      inherit path;
    }).narHash;

  # For a package derivation on one system, maps each output name to its store
  # path. `manifest` handles the system and package mapping.
  outputPaths =
    package:
    builtins.listToAttrs (
      map (output: {
        name = output;
        value = package.${output}.outPath;
      }) (package.outputs or [ "out" ])
    );

  # For a directory `path`, returns its directory paths and non-directory
  # entry paths for watching. Includes `path` itself in `directories`.
  tree =
    path:
    let
      entries = builtins.readDir path;
      subtrees = map (
        name:
        let
          childPath = "${path}/${name}";
        in
        if entries.${name} == "directory" then
          tree childPath
        else
          {
            directories = [ ];
            files = [ childPath ];
          }
      ) (builtins.attrNames entries);
    in
    {
      directories = [ path ] ++ builtins.concatMap (subtree: subtree.directories) subtrees;
      files = builtins.concatMap (subtree: subtree.files) subtrees;
    };
in
{
  # Returns the NAR hash of `path`.
  narHash = narHash;

  # Returns `path`'s NAR hash and the paths the extension should watch for
  # changes: `{ hash, directories, files }`.
  scan = path: tree path // { hash = narHash path; };

  # Returns the NAR hash of `path` and each package output's store path, grouped
  # by system and package. For example:
  # {
  #   "hash": "...",
  #   "store_paths": {
  #     "x86_64-linux": {
  #       "hello": { "out": "/nix/store/..." },
  #       "zlib": {
  #         "out": "/nix/store/...",
  #         "dev": "/nix/store/...",
  #       },
  #     },
  #   },
  # }
  manifest = path: {
    hash = narHash path;
    store_paths = builtins.mapAttrs (
      _system: builtins.mapAttrs (_package: outputPaths)
    ) (builtins.getFlake "path:${path}").packages;
  };

  # Returns the store paths of every output of `package` for the current
  # system. `manifestFile` must contain a manifest for `path`; throws if its hash
  # is stale or it has no entry for this package and system.
  storePaths =
    {
      manifestFile,
      path,
      package,
    }:
    let
      manifest = builtins.fromJSON (builtins.readFile manifestFile);
      system = builtins.currentSystem;
    in
    if manifest.hash != narHash path then
      throw "ignoring stale store paths in '${manifestFile}'"
    else
      manifest.store_paths.${system}.${package}
        or (throw "'${manifestFile}' has no store path of '${package}' for '${system}'");
}
