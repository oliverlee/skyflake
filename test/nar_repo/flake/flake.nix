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
            # The package consumer treats out as a directory. These fixture
            # packages produce files, so they use a named output instead.
            outputs = [ "result" ];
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
              data = mkPackage system "skyflake-nar-data" "printf %s \"$salt\" > $result" { };
              library = mkPackage system "skyflake-nar-library" "printf %s \"$data\" > $result" {
                inherit data;
              };
              # The generator writes the library's path into the tool. Only the
              # build needs the generator, so its path must be absent at runtime.
              generator = mkPackage system "skyflake-nar-generator" ''
                echo 'printf %s "$library" > "$result"' > "$result"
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
