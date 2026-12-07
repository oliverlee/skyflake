# The outputs of the flake generated for a `nix_packages.inline_flake` tag.
#
#   inputs: `{input-name: flake}`
#   packages: `{package-name: package_entry}`
#   systems: `[system]`
#
# Returns `{packages = {system: {package-name: derivation}};}`.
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
