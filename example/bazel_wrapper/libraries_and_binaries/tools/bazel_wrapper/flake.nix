{
  description = "tools and libraries of Bazel for the bazel_wrapper example";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
    in
    {
      packages = nixpkgs.lib.genAttrs systems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          # `tools/bazel` sets the PATH to `bin/` of this package, and the
          # LD_LIBRARY_PATH to `lib/`.
          default = pkgs.buildEnv {
            name = "bazel-env";
            paths = [
              # Linking only `/bin` keeps the libraries of the tools, e.g.
              # `nix`, off the LD_LIBRARY_PATH.
              (pkgs.buildEnv {
                name = "bazel-tools";
                # `nix` for the `nix_packages` repositories, and the tools of
                # the test runner of Bazel, e.g. `test-setup.sh`
                # https://github.com/bazelbuild/bazel/blob/4ce937baa8eaf49fc459964e346efd46b94fb451/tools/test/test-setup.sh
                paths = with pkgs; [
                  bash
                  coreutils
                  findutils
                  gawk
                  gnugrep
                  gnused
                  nix
                ];
                pathsToLink = [ "/bin" ];
              })
            ]
            ++ map pkgs.lib.getLib (
              with pkgs;
              [
                # loaded by `//ld_library_path:dlopen_test`
                brotli
              ]
            );
            pathsToLink = [
              "/bin"
              "/lib"
            ];
          };
        }
      );
    };
}
