"""Helpers that run `nix-store`"""

visibility(["//private/remote_cache"])

def _nix_store(rctx):
    """Returns the nix-store executable alongside the nix on the PATH"""
    nix_bin = rctx.which("nix")
    if not nix_bin:
        fail("'nix' not found on the PATH. See https://nixos.org/download/")

    # `nix` on the PATH is usually a symlink into the Nix installation, e.g.
    # from a profile.
    return nix_bin.realpath.dirname.get_child("nix-store")

# Timeouts for `nix-store` commands
QUERY_TIMEOUT_SECONDS = 5 * 60

# Limit the number of paths passed to each `nix-store` invocation to avoid
# exceeding the operating system's command-line length limit (`ARG_MAX`).
# 1,000 typical store paths occupy about 100 KB of arguments.
_STORE_PATHS_PER_QUERY = 1000

def nix_store_query(rctx, query, store_paths):
    """Runs `nix-store --query` on the given store paths

    https://nix.dev/manual/nix/latest/command-ref/nix-store/query

    The paths are queried in batches to avoid exceeding the operating
    system's command-line length limit.

    Args:
      rctx: The repository context.
      query: The query option, e.g. `--requisites` or `--outputs`.
      store_paths: The store paths to query.

    Returns:
      The store paths printed by `nix-store`, in batch order. A store path
      may appear more than once if it is returned by multiple batches.
    """
    nix_store = _nix_store(rctx)
    results = []
    for start in range(0, len(store_paths), _STORE_PATHS_PER_QUERY):
        result = rctx.execute(
            [
                nix_store,
                "--query",
                query,
            ] + store_paths[start:start + _STORE_PATHS_PER_QUERY],
            timeout = QUERY_TIMEOUT_SECONDS,
        )
        if result.return_code != 0:
            fail("'nix-store --query {query}' failed:\n{stderr}".format(
                query = query,
                stderr = result.stderr,
            ))
        results.extend(result.stdout.splitlines())
    return results
