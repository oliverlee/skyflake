"""Returns the derivation paths of packages in a flake's build closure"""

load("//private/flake:nix_command.bzl", "EVAL_TIMEOUT_SECONDS", "nix")

visibility(["//private/remote_cache"])

_PACKAGE_BUILD_CLOSURE_NIX = Label("//private/remote_cache:package_build_closure.nix")

def package_derivation_paths(rctx, *, flake_file, hash, packages):
    """Returns the `.drv` paths of the requested packages across all systems

    Evaluates the packages without building them, writing their `.drv` files
    and the `.drv` files of their build dependencies to the Nix store.

    Args:
      rctx: The repository context.
      flake_file: Label of the flake's `flake.nix`.
      hash: Expected NAR hash of the flake.
      packages: Names of packages in the flake's `packages` output. Packages
        not provided by a system are skipped.

    Returns:
      The `.drv` paths of the requested packages.
    """

    # A `path:` flake can't use a path with a symlink in it.
    path = rctx.path(flake_file).realpath.dirname
    rctx.watch(_PACKAGE_BUILD_CLOSURE_NIX)
    result = nix(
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
    if result.return_code != 0:
        fail("failed to evaluate the packages of '{path}':\n{stderr}".format(
            path = path,
            stderr = result.stderr,
        ))
    return json.decode(result.stdout)
