"""Finds the store paths of each package that no Nix binary cache has.

A preview of the walk in `missing_paths.bash`, written in Starlark.
"""

load("//private/flake:nix_command.bzl", "nix")

visibility("//private/nix_packages")

# Bound on the levels of the walk, above the depth of any build graph.
# Starlark has no `while`.
_MAX_DEPTH = 1000

def _lines(mctx, args, error):
    """Runs `nix-store` and returns the lines of its stdout.

    Args:
      mctx: The module context.
      args: Arguments to `nix-store`.
      error: The message of the failure if `nix-store` fails.

    Returns:
      The lines of stdout.
    """
    result = mctx.execute([mctx.which("nix-store")] + args)
    if result.return_code != 0:
        fail("{error}:\n{stderr}".format(error = error, stderr = result.stderr))
    return result.stdout.splitlines()

def _substituters(mctx):
    """Returns the substituters that aren't the local store."""
    result = nix(mctx, ["config", "show", "substituters"])
    if result.return_code != 0:
        fail("failed to read the substituters:\n" + result.stderr)
    return [
        url
        for url in result.stdout.split()
        if url not in ("auto", "daemon", "local") and
           not url.startswith(("unix://", "local://", "/"))
    ]

def _find_cached(mctx, paths, substituters, cached):
    """Adds the store paths `paths` that a substituter has to `cached`.

    Each substituter is asked only for the paths that the substituters before
    it don't have. `mctx.execute` blocks, so the queries run one at a time.
    """
    for substituter in substituters:
        for path in paths:
            if path in cached:
                continue
            result = nix(mctx, [
                "path-info",
                "--option",
                "substituters",
                "",
                "--store",
                substituter,
                path,
            ])
            if result.return_code == 0:
                cached[path] = True
            elif "is not valid" not in result.stderr:
                fail("failed to query '{substituter}' for '{path}':\n{stderr}".format(
                    path = path,
                    stderr = result.stderr,
                    substituter = substituter,
                ))

def _walk(mctx, roots, substituters):
    """Walks the build graphs of all roots together.

    Each derivation is queried once.

    Returns:
      A dict from each derivation that isn't cached to its outputs and
      references.
    """
    cached = {}
    uncached = {}
    queued = {drv: None for drv in roots}
    frontier = list(queued)
    for _ in range(_MAX_DEPTH):
        if not frontier:
            return uncached
        outputs = {
            drv: _lines(
                mctx,
                ["--query", "--outputs", drv],
                "failed to read the outputs of '{}'".format(drv),
            )
            for drv in frontier
        }
        _find_cached(
            mctx,
            [path for paths in outputs.values() for path in paths],
            substituters,
            cached,
        )
        next = []
        for drv in frontier:
            if all([path in cached for path in outputs[drv]]):
                continue
            references = _lines(
                mctx,
                ["--query", "--references", drv],
                "failed to read the references of '{}'".format(drv),
            )
            uncached[drv] = outputs[drv] + references
            for reference in references:
                if reference.endswith(".drv") and reference not in queued:
                    queued[reference] = None
                    next.append(reference)
        frontier = next
    fail("a build graph of {} is deeper than {} levels".format(roots, _MAX_DEPTH))

def _missing_of(root, uncached):
    """Returns the outputs and input sources of the uncached derivations of `root`."""
    missing = {}
    seen = {}
    frontier = [root]
    for _ in range(_MAX_DEPTH):
        if not frontier:
            return list(missing)
        next = []
        for drv in frontier:
            if drv in seen or drv not in uncached:
                continue
            seen[drv] = True
            for path in uncached[drv]:
                if path.endswith(".drv"):
                    next.append(path)
                else:
                    missing[path] = None
        frontier = next
    fail("the build graph of {} is deeper than {} levels".format(root, _MAX_DEPTH))

def missing_paths(mctx, *, drvs):
    """Finds the store paths that a build of each package can't substitute.

    Args:
      mctx: The module context.
      drvs: A dict from each system to a dict from each package to its
        derivation path.

    Returns:
      A dict from each system to a dict from each package to the store paths
      that no substituter has. Packages without such paths are left out.
    """
    roots = sorted({
        drv: None
        for packages in drvs.values()
        for drv in packages.values()
    })
    uncached = _walk(mctx, roots, _substituters(mctx))
    missing = {}
    for system, packages in drvs.items():
        for package, drv in packages.items():
            paths = _missing_of(drv, uncached)
            if paths:
                missing.setdefault(system, {})[package] = paths
    return missing
