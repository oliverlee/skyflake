{
  description = "packages for the build closure test of skyflake";

  outputs =
    { self }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      # The test evaluates the packages without building them. The packages
      # don't depend on nixpkgs, to avoid fetching and evaluating it.
      package =
        system: name: inputs:
        derivation (
          {
            inherit name system;
            builder = "/bin/sh";
            args = [
              "-c"
              "printf %s \"$name\" > $out"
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
              generator = package system "skyflake-generator" { };
              library = package system "skyflake-library" {
                inherit generator;
                source = ./source.txt;
              };
            in
            {
              inherit library;
              tool = package system "skyflake-tool" { inherit library; };
              # `MODULE.bazel` has no `package` tag for this package.
              untagged = package system "skyflake-untagged" { };
            };
        }) systems
      );
    };
}
