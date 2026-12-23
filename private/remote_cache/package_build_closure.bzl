"""Finds the Nix build instructions (`.drv` files) for a flake's packages"""

load("//private/flake:nix_command.bzl", "EVAL_TIMEOUT_SECONDS", "nix")

visibility(["//private/remote_cache"])

_PACKAGE_BUILD_CLOSURE_NIX = Label("//private/remote_cache:package_build_closure.nix")

def evaluate_packages(rctx, *, flake_file, hash, packages):
    """Runs `nix eval` to get the requested packages' `.drv` paths

    For example, requesting `hello` reads `packages.<system>.hello.drvPath`
    for each system where the flake defines `hello`. Nix writes the
    derivations and their source inputs to the local store without building
    the packages.

    Args:
      rctx: The repository context.
      flake_file: Label of the flake's `flake.nix`.
      hash: Expected NAR hash of the flake.
      packages: Package names under `packages.<system>` in the flake.

    Returns:
      Bazel's result from running the command. If `return_code` is zero,
      `stdout` contains JSON such as `["/nix/store/<hash>-hello.drv"]`.
      Otherwise, `stderr` contains Nix's error message.
    """

    # A `path:` flake can't use a path with a symlink in it.
    path = rctx.path(flake_file).realpath.dirname
    return nix(
        rctx,
        [
            "eval",
            "--impure",
            "--json",
            "--expr",
            "import {nix_file} (builtins.fromJSON {args})".format(
                nix_file = json.encode(str(rctx.path(_PACKAGE_BUILD_CLOSURE_NIX))),
                # The inner `json.encode` serializes the arguments as JSON. The outer one
                # escapes that JSON as a Nix string.
                args = json.encode(json.encode({
                    "hash": hash,
                    "packages": packages,
                    "path": str(path),
                })),
            ),
        ],
        timeout = EVAL_TIMEOUT_SECONDS,
    )

def package_derivation_paths(rctx, *, flake_file, hash, packages):
    """Returns the store paths of the requested packages' `.drv` files

    Fails the repository fetch if Nix cannot evaluate the packages.

    Args:
      rctx: The repository context.
      flake_file: Label of the flake's `flake.nix`.
      hash: Expected NAR hash of the flake.
      packages: Package names under `packages.<system>` in the flake.

    Returns:
      A list of `.drv` paths across the systems that define the packages.
    """
    rctx.watch(_PACKAGE_BUILD_CLOSURE_NIX)
    result = evaluate_packages(rctx, flake_file = flake_file, hash = hash, packages = packages)
    if result.return_code != 0:
        fail("failed to evaluate the packages of '{flake_file}':\n{stderr}".format(
            flake_file = flake_file,
            stderr = result.stderr,
        ))
    return json.decode(result.stdout)
