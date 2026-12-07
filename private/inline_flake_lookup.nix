# Finds a package of an inline flake the way `nix build <input>#<path>` finds
# it: in `packages.<system>` of the input, then in `legacyPackages.<system>`.
#
#   inputs: `{input-name: flake}`
#   system: The system to find the package for.
#   entry: `{input = input-name; path = [attribute]; ...}`, a `package_entry`
inputs: system:
{ input, path, ... }:
let
  # The value at the attribute path `path` of `set`, or null.
  find = set: builtins.foldl' (value: name: value.${name} or null) set path;

  flake = inputs.${input};
  package = find (flake.packages.${system} or null);
  legacyPackage = find (flake.legacyPackages.${system} or null);
in
if package != null then
  package
else if legacyPackage != null then
  legacyPackage
else
  throw "input ${input} has no package ${builtins.concatStringsSep "." path} for ${system}"
