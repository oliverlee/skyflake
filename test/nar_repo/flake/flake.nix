{
  description = "packages for the NAR repository test of skyflake";

  outputs =
    { self }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      # Each run gets its own store paths so cleanup can delete its packages.
      # Using /bin/sh as the builder keeps this fixture independent of nixpkgs.
      salt = builtins.readFile ./salt;

      mkPackage =
        system: name: script: inputs:
        derivation (
          {
            inherit name salt system;
            builder = "/bin/sh";
            args = [
              "-c"
              script
            ];
          }
          // inputs
        );
    in
    {
      packages = builtins.listToAttrs (
        map (system: {
          name = system;
          value =
            let
              library = mkPackage system "skyflake-nar-library" "printf %s \"$salt\" > $out" { };
            in
            {
              inherit library;
              # The tool's output contains the library's store path, so the
              # tool's NAR refers to a store path outside its repository.
              tool = mkPackage system "skyflake-nar-tool" "printf %s \"$library\" > $out" {
                inherit library;
              };
            };
        }) systems
      );
    };
}
