{
  description = "packages for the package tests of skyflake";

  outputs =
    { self }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      # The packages don't depend on nixpkgs, to avoid fetching and evaluating
      # it in the test. Without coreutils, the builder can write a file but
      # not a directory. A file can't be `out`: `flake_package` links the
      # contents of `out` at the repository root. The package writes its file
      # to a `data` output.
      package =
        name: content: system:
        derivation {
          inherit name content system;
          builder = "/bin/sh";
          args = [
            "-c"
            "printf %s \"$content\" > $data"
          ];
          outputs = [ "data" ];
        };
    in
    {
      packages = builtins.listToAttrs (
        map (system: {
          name = system;
          value = {
            # `package.bash` writes the test name to `name` so that each test
            # has its own unique store path.
            cached = package "skyflake-cached" (builtins.readFile ./name) system;
            # `package.bash` writes the time to `timestamp`, so no cache has
            # this package.
            build-test = package "skyflake-build-test" (builtins.readFile ./timestamp) system;
          };
        }) systems
      );
    };
}
