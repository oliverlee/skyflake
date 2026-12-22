"""Helpers that run `nix-store`"""

visibility([
    "//private/nix_packages",
    "//private/remote_cache",
])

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
DUMP_TIMEOUT_SECONDS = 5 * 60

# Limit the number of paths passed to each `nix-store` invocation to avoid
# exceeding the operating system's command-line length limit (`ARG_MAX`).
# 1,000 typical store paths occupy about 100 KB of arguments.
_STORE_PATHS_PER_QUERY = 1000

def _run_for_paths(rctx, *, args, store_paths, timeout):
    """Runs `nix-store` on batches of store paths

    A large closure can exceed the operating system's command-line length
    limit. Each invocation gets the same options and a batch of paths.

    Args:
      rctx: The repository context.
      args: Arguments before the paths, e.g. `["--query", "--references"]`.
      store_paths: The store paths to pass to `nix-store`.
      timeout: Timeout in seconds for each batch.

    Returns:
      `(lines, None)` on success, where `lines` contains the stdout lines
      in batch order. If a batch fails, the function stops and returns
      `(None, result)`, where `result` is the failed batch's `rctx.execute`
      result. It discards earlier output so callers can't mistake a partial
      result for a complete one.
    """
    nix_store = _nix_store(rctx)
    lines = []
    for start in range(0, len(store_paths), _STORE_PATHS_PER_QUERY):
        batch = store_paths[start:start + _STORE_PATHS_PER_QUERY]
        result = rctx.execute([nix_store] + args + batch, timeout = timeout)
        if result.return_code != 0:
            return None, result
        lines.extend(result.stdout.splitlines())
    return lines, None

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
      The output lines from `nix-store`, in batch order. For example,
      `--references` prints store paths and `--hash` prints NAR hashes.
    """
    lines, error = _run_for_paths(
        rctx,
        args = ["--query", query],
        store_paths = store_paths,
        timeout = QUERY_TIMEOUT_SECONDS,
    )
    if error != None:
        fail("'nix-store --query {query}' failed:\n{stderr}".format(
            query = query,
            stderr = error.stderr,
        ))
    return lines

def nix_store_missing_paths(rctx, *, store_paths, options = [], timeout = QUERY_TIMEOUT_SECONDS):
    """Checks which paths are missing from the local Nix store

    Args:
      rctx: The repository context.
      store_paths: Paths to check.
      options: Command-line options for the flake's Nix settings.
      timeout: Timeout in seconds for each batch.

    Returns:
      `(missing_paths, None)` on success. On failure, returns
      `(None, failed_result)` so the package rule can try a build.
    """
    return _run_for_paths(
        rctx,
        args = ["--check-validity", "--print-invalid"] + options,
        store_paths = store_paths,
        timeout = timeout,
    )

def nix_store_is_valid(rctx, store_path):
    """Checks whether the local Nix store considers a path valid

    Args:
      rctx: The repository context.
      store_path: The Nix store path to check.

    Returns:
      True if the path is valid in the local Nix store, False otherwise.
    """
    missing, error = nix_store_missing_paths(rctx, store_paths = [store_path])
    if error != None:
        fail("'nix-store --check-validity' failed:\n" + error.stderr)
    return not missing

def nix_store_dump(rctx, store_path, nar):
    """Writes the contents of a store path to a NAR file

    https://nix.dev/manual/nix/latest/command-ref/nix-store/dump

    Args:
      rctx: The repository context.
      store_path: The Nix store path to archive.
      nar: Path of the file to write, relative to the repository root.
    """

    # Repository rules can't read --shell_executable. Find Bash on the
    # repository PATH to redirect the binary NAR directly to a file.
    bash = rctx.which("bash")
    if not bash:
        fail("'bash' not found on the PATH")

    result = rctx.execute(
        [
            bash,
            "-c",
            'mkdir -p "$(dirname "$3")" && exec "$1" --dump "$2" > "$3"',
            "bash",
            _nix_store(rctx),
            store_path,
            rctx.path(nar),
        ],
        timeout = DUMP_TIMEOUT_SECONDS,
    )
    if result.return_code != 0:
        fail("'nix-store --dump {path}' failed:\n{stderr}".format(
            path = store_path,
            stderr = result.stderr,
        ))
