# Resolves the package entries of a generated inline flake for each system.
#
# Arguments:
#   inputs: Map of input names to flakes.
#   packages: Map of package names to entries that identify an input and an
#     attribute path. For example, `nixpkgs#python3Packages.black` is:
#       { input = "nixpkgs"; path = [ "python3Packages" "black" ]; ... }
#   systems: Systems to resolve the packages for, e.g. `[ "aarch64-darwin" ]`.
#
# Returns `{ packages = { system = { package-name = derivation; }; }; }`.
# Looks up each package in `packages.<system>` first, then in
# `legacyPackages.<system>`.
{
  inputs,
  packages,
  systems,
}:
let
  lookup = import ./lookup.nix inputs;
in
{
  packages = builtins.listToAttrs (
    map (system: {
      name = system;
      value = builtins.mapAttrs (_name: lookup system) packages;
    }) systems
  );
}
