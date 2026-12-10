# Looks up a package in an input flake using the same search order as
# `nix build <input>#<path>`: first `packages.<system>.<path>`, then
# `legacyPackages.<system>.<path>`.
#
# Arguments:
#   inputs: Map of input names to flakes.
#   system: The target system e.g. "aarch64-darwin".
#   entry: Package entry specifying the input and attribute path e.g.
#     `nixpkgs#python3Packages.black` is represented as:
#       { input = "nixpkgs"; path = [ "python3Packages" "black" ]; ... }
#
# Returns the value at the first matching attribute path. Throws if neither
# output set contains the package.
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
  throw "input '${input}' has no package '${builtins.concatStringsSep "." path}' for '${system}'"
