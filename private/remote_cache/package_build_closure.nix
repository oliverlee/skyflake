# Returns the `.drv` path of each package in `packages` of the flake in the
# directory `path`, across all systems that provide the package. Evaluating a
# package writes its `.drv` file and its dependencies to the Nix store.
# Throws if the flake's NAR hash isn't `hash`.
{
  hash,
  packages,
  path,
}:
let
  flake = builtins.getFlake "path:${path}";

  packageDerivationPaths =
    systemPackages:
    builtins.map (package: systemPackages.${package}.drvPath) (
      builtins.filter (package: builtins.hasAttr package systemPackages) packages
    );
in
if flake.narHash != hash then
  throw "the NAR hash of '${path}' does not match '${hash}'"
else
  builtins.concatMap packageDerivationPaths (builtins.attrValues flake.packages)
