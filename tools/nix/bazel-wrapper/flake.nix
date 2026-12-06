{
  description = "flake defining files needed to bootstrap bazelisk";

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
          default = pkgs.buildEnv {
            name = "bazel-env";
            # `git` instead of `gitMinimal` depends on perl and python3. On
            # macOS, python3 depends on clang, llvm and the Apple SDK: most of
            # the closure.
            paths =
              with pkgs;
              [
                bash
                coreutils
                findutils
                gawk
                gitMinimal
                gnugrep
                gnused
                gnutar
                nix
              ]
              # On macOS, the Nix garbage collector runs `lsof` to find runtime
              # roots.
              ++ lib.optionals stdenv.hostPlatform.isDarwin [ lsof ];
            pathsToLink = [ "/bin" ];
          };
        }
      );
    };
}
