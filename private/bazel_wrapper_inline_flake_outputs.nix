# The outputs of the flake generated for a `bazel_wrapper.inline_flake` tag.
#
#   inputs: `{input-name: flake}`, with `nixpkgs` for `buildEnv`
#   packages: `[package_entry]`
#   libraries: `[package_entry]`
#   systems: `[system]`
#
# Returns `{packages = {system: {default = derivation;};};}`. `bin/` of the
# derivation links `bin/` of each package, and `lib/` links `lib/` of each
# library.
{
  inputs,
  packages,
  libraries,
  systems,
}:
let
  lookup = import ./lookup.nix inputs;

  env =
    system:
    let
      buildEnv = lookup system {
        input = "nixpkgs";
        path = [ "buildEnv" ];
      };
      find = map (lookup system);
    in
    buildEnv {
      name = "bazel-env";
      paths = [
        # Linking only `/bin` of the packages keeps their libraries, e.g. the
        # libraries of `nix`, off the `LD_LIBRARY_PATH`.
        (buildEnv {
          name = "bazel-tools";
          paths = find packages;
          pathsToLink = [ "/bin" ];
        })
      ]
      ++ map inputs.nixpkgs.lib.getLib (find libraries);
      pathsToLink = [
        "/bin"
        "/lib"
      ];
    };
in
{
  packages = builtins.listToAttrs (
    map (system: {
      name = system;
      value.default = env system;
    }) systems
  );
}
