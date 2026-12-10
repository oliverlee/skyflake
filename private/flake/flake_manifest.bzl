"""Helpers that evaluate flakes and build their output manifests."""

load(":nix_command.bzl", "EVAL_TIMEOUT_SECONDS", "nix")

visibility([
    "//extensions",
    "//private/bazel_wrapper",
    "//private/flake",
    "//private/nix_packages",
])

_FLAKE_MANIFEST_NIX = Label("//private/flake:flake_manifest.nix")

def _eval_flake(mctx, function, flake_file):
    """Evaluates a function of `flake_manifest.nix` for `flake_file`.

    Args:
      mctx: The module context.
      function: A function exported by `flake_manifest.nix`.
      flake_file: The flake's `flake.nix` file, or its path.

    Returns:
      The decoded JSON value of the function.
    """
    flake_path = mctx.path(flake_file)
    if flake_path.basename != "flake.nix":
        fail("'{}' is not a flake.nix".format(flake_file))

    # A `path:` flake can't use a path with a symlink in it.
    path = flake_path.realpath.dirname
    result = nix(
        mctx,
        [
            "eval",
            "--impure",
            "--json",
            "--expr",
            "(import {flake_manifest_nix}).{function} {path}".format(
                path = json.encode(str(path)),
                function = function,
                flake_manifest_nix = json.encode(str(mctx.path(_FLAKE_MANIFEST_NIX))),
            ),
        ],
        timeout = EVAL_TIMEOUT_SECONDS,
    )
    if result.return_code != 0:
        fail("failed to evaluate '{function}' of '{path}':\n{stderr}".format(
            function = function,
            path = path,
            stderr = result.stderr,
        ))
    return json.decode(result.stdout)

def flake_hash(mctx, flake_file):
    """Returns the NAR hash of the flake located by `flake_file`.

    Args:
      mctx: The module context.
      flake_file: A `flake.nix` Label or path to a generated `flake.nix`.
    """
    return _eval_flake(mctx, "narHash", flake_file)

def manifest_with_known_hash(mctx, *, flake_file, facts, hash):
    """Returns a cached manifest for a known flake hash, or evaluates it.

    Args:
      mctx: The module context.
      flake_file: A `flake.nix` Label or path to a generated `flake.nix`.
      facts: Prior extension data keyed by hash, with store paths in each
        value.
      hash: NAR hash of the flake, computed by `scan` or `narHash`.
    """
    if hash in facts:
        return {
            "hash": hash,
            "store_paths": facts[hash]["store_paths"],
        }
    return _eval_flake(mctx, "manifest", flake_file)

def manifest(mctx, *, flake_file, facts):
    """Returns the output manifest for the flake located by `flake_file`.

    Scans the flake directory to compute its NAR hash, then reuses the fetch
    paths in `facts` for that hash if present. Otherwise, evaluates the flake
    to get its output paths. Files in the root module are watched for changes.

    Args:
      mctx: The module context.
      flake_file: Label of `flake.nix`.
      facts: Prior extension data keyed by NAR hash, with store paths in each
        value.

    Returns:
      A manifest with the flake's NAR hash and store paths by system.
    """
    scan = _eval_flake(mctx, "scan", flake_file)

    # watch files in the main module (falsey `repo_name`)
    if not flake_file.repo_name:
        for directory in scan["directories"]:
            mctx.path(directory).readdir(watch = "yes")
        for file in scan["files"]:
            mctx.watch(file)

    return manifest_with_known_hash(
        mctx,
        flake_file = flake_file,
        hash = scan["hash"],
        facts = facts,
    )
