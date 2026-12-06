"""Helpers that evaluate and record the fetch paths of flakes in module extensions."""

load(":nix.bzl", "nix")

visibility("//...")

_FETCH_PATHS_NIX = Label("//private:fetch_paths.nix")

# Evaluating the fetch paths evaluates the flake for every system it lists.
# This fetches the inputs of the flake, e.g. nixpkgs.
_EVAL_TIMEOUT_SECONDS = 30 * 60

_EVAL_EXPR = """
(import {fetch_paths_nix}).{function} {dir}
"""

def eval_flake_dir(mctx, function, dir):
    """Evaluates a function of `fetch_paths.nix` for a flake directory.

    Args:
      mctx: The module context.
      function: `scan` or `fetchPaths`.
      dir: Directory of the flake, a path without symlinks.

    Returns:
      The decoded JSON value of the function.
    """
    result = nix(
        mctx,
        [
            "eval",
            "--impure",
            "--json",
            "--expr",
            _EVAL_EXPR.format(
                dir = json.encode(str(dir)),
                function = function,
                fetch_paths_nix = json.encode(str(mctx.path(_FETCH_PATHS_NIX))),
            ),
        ],
        timeout = _EVAL_TIMEOUT_SECONDS,
    )
    if result.return_code != 0:
        fail("failed to evaluate {} of {}:\n{}".format(
            function,
            dir,
            result.stderr,
        ))
    return json.decode(result.stdout)

def fetch_paths_of(mctx, *, flake_file, facts):
    """Returns the fetch paths of a flake from the facts, or generates them.

    Args:
      mctx: The module context.
      flake_file: Label of `flake.nix`.
      facts: Facts recorded by the previous evaluation of the extension.

    Returns:
      `(nar-hash(flake), fetch-paths(flake))`
    """

    # a `path:` flake can't use a path with a symlink in it, e.g. a module
    # added with `local_path_override`
    dir = mctx.path(flake_file).realpath.dirname

    scan = eval_flake_dir(mctx, "scan", dir)

    # watch files in the main module (falsey `repo_name`)
    if not flake_file.repo_name:
        for scanned_dir in scan["dirs"]:
            mctx.path(scanned_dir).readdir(watch = "yes")
        for file in scan["files"]:
            mctx.watch(file)

    hash = scan["hash"]
    fetch_paths = facts[hash] if hash in facts else eval_flake_dir(mctx, "fetchPaths", dir)
    return hash, fetch_paths

def extension_metadata(mctx, *, facts, recorded):
    """Returns the metadata of an extension that records fetch paths.

    Args:
      mctx: The module context.
      facts: `mctx.facts`, or `None` before Bazel 8.5.
      recorded: `{nar-hash(flake): fetch-paths(flake)}`

    Returns:
      The result of `mctx.extension_metadata`.
    """

    # Bazel 8.5 records facts in `MODULE.bazel.lock`. Earlier versions record
    # fetch paths in the extension-generated repositories by marking the
    # extension as *not* reproducible.
    if facts == None:
        return mctx.extension_metadata(reproducible = False)

    return mctx.extension_metadata(reproducible = True, facts = recorded)
