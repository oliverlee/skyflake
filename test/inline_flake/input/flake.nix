{
  description = "input of the inline_flake tests of skyflake";

  outputs =
    { self }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      # `inline_flake.bash` writes the time to `timestamp`. Each test run then
      # has new store paths, missing from binary caches and the local store.
      # The package repositories build them from the flake: the fallback
      # build checked by the test, instead of a fetch after the first run.
      #
      # The packages don't depend on nixpkgs, to avoid fetching and evaluating
      # it in the test. Without coreutils, the builder can write a file but
      # not a directory. A file can't be `out`: `flake_package` links the
      # contents of `out` at the repository root. The package writes its file
      # to a `data` output.
      package =
        name: content: system:
        derivation {
          inherit name content system;
          timestamp = builtins.readFile ./timestamp;
          builder = "/bin/sh";
          args = [
            "-c"
            "printf %s \"$content\" > $data"
          ];
          outputs = [ "data" ];
        };

      forAllSystems =
        f:
        builtins.listToAttrs (
          map (system: {
            name = system;
            value = f system;
          }) systems
        );
    in
    {
      packages = forAllSystems (system: {
        a = package "skyflake-inline-a" "a from packages" system;
      });
      legacyPackages = forAllSystems (system: {
        a = package "skyflake-inline-a" "a from legacyPackages" system;
        nested.b = package "skyflake-inline-b" "b from legacyPackages" system;
      });
    };
}
