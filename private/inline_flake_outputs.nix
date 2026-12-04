# The outputs of the flake generated for an `inline_flake` tag.
#
#   inputs: `{input-name: flake}`
#   packages: `{package-name: {input = input-name; path = [attribute];}}`
#   systems: `[system]`
#
# Returns `{packages = {system: {package-name: derivation}};}`. Each package is
# found the way `nix build <input>#<path>` finds it: in `packages.<system>` of
# the input, then in `legacyPackages.<system>`.
inputs:
{ packages, systems }:
let
  # The value at the attribute path `path` of `set`, or null.
  find = set: path: builtins.foldl' (value: name: value.${name} or null) set path;

  # Like `nix build`, looks in `packages`, then in `legacyPackages`.
  lookup =
    system:
    { input, path }:
    let
      flake = inputs.${input};
      package = find (flake.packages.${system} or null) path;
      legacyPackage = find (flake.legacyPackages.${system} or null) path;
    in
    if package != null then
      package
    else if legacyPackage != null then
      legacyPackage
    else
      throw "input ${input} has no package ${builtins.concatStringsSep "." path} for ${system}";
in
{
  packages = builtins.listToAttrs (
    map (system: {
      name = system;
      value = builtins.mapAttrs (_name: lookup system) packages;
    }) systems
  );
}
