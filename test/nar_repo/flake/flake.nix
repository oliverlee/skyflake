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
              data = mkPackage system "skyflake-nar-data" "printf %s \"$salt\" > $out" { };
              library = mkPackage system "skyflake-nar-library" "printf %s \"$data\" > $out" {
                inherit data;
              };
              # The generator writes the library's path into the tool. Only the
              # build needs the generator, so its path must be absent at runtime.
              generator = mkPackage system "skyflake-nar-generator" ''
                echo 'printf %s "$library" > "$out"' > "$out"
              '' { };
            in
            {
              inherit data generator library;
              tool = mkPackage system "skyflake-nar-tool" ". \"$generator\"" {
                inherit generator library;
              };
            };
        }) systems
      );
    };
}
