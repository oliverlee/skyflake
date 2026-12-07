{
  description = "tools on the PATH of Bazel for the bazel_wrapper example";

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
          # `tools/bazel` sets the PATH to `bin/` of this package.
          default = pkgs.buildEnv {
            name = "bazel-env";
            # `hello` for `//hello:hello_test`, `nix` for the `nix_packages`
            # repositories, and the tools of the test runner of Bazel, e.g.
            # `test-setup.sh`
            # https://github.com/bazelbuild/bazel/blob/4ce937baa8eaf49fc459964e346efd46b94fb451/tools/test/test-setup.sh
            paths = with pkgs; [
              bash
              coreutils
              findutils
              gawk
              gnugrep
              gnused
              hello
              nix
            ];
            pathsToLink = [ "/bin" ];
          };
        }
      );
    };
}
