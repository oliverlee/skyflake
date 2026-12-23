"""Helpers that run `nix-store`"""

load(":nix_command.bzl", "execute")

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

_PATHS_FILE = "skyflake-nix-store-paths.txt"

def _run_for_paths(rctx, *, args, store_paths, timeout):
    """Runs `nix-store` on store paths

    Passes more than one path on standard input. A large closure would
    exceed the operating system's command-line length limit.

    Args:
      rctx: The repository context.
      args: Arguments before the paths, e.g. `["--query", "--references"]`.
      store_paths: The store paths to pass to `nix-store`.
      timeout: Timeout in seconds.

    Returns:
      The result of `rctx.execute`.
    """
    command = [_nix_store(rctx)] + args
    if len(store_paths) <= 1:
        return rctx.execute(command + store_paths, timeout = timeout)

    paths_file = rctx.path(_PATHS_FILE)
    rctx.file(paths_file, "\n".join(store_paths) + "\n", executable = False)
    result = execute(
        rctx,
        command + ["--stdin"],
        timeout = timeout,
        stdin = paths_file,
    )
    rctx.delete(paths_file)
    return result

def nix_store_query(rctx, query, store_paths):
    """Runs `nix-store --query` on the given store paths

    https://nix.dev/manual/nix/latest/command-ref/nix-store/query

    Args:
      rctx: The repository context.
      query: The query option, e.g. `--requisites` or `--outputs`.
      store_paths: The store paths to query.

    Returns:
      The output lines from `nix-store`. For example, `--references` prints
      store paths and `--hash` prints NAR hashes.
    """
    result = _run_for_paths(
        rctx,
        args = ["--query", query],
        store_paths = store_paths,
        timeout = QUERY_TIMEOUT_SECONDS,
    )
    if result.return_code != 0:
        fail("'nix-store --query {query}' failed:\n{stderr}".format(
            query = query,
            stderr = result.stderr,
        ))
    return result.stdout.splitlines()

def nix_store_missing_paths(rctx, *, store_paths, options = [], timeout = QUERY_TIMEOUT_SECONDS):
    """Checks which paths are missing from the local Nix store

    Args:
      rctx: The repository context.
      store_paths: Paths to check.
      options: Command-line options for the flake's Nix settings.
      timeout: Timeout in seconds.

    Returns:
      `(missing_paths, None)` on success. On failure, returns
      `(None, failed_result)` so the package rule can try a build.
    """
    result = _run_for_paths(
        rctx,
        args = ["--check-validity", "--print-invalid"] + options,
        store_paths = store_paths,
        timeout = timeout,
    )
    if result.return_code != 0:
        return None, result
    return result.stdout.splitlines(), None

def nix_store_realise(rctx, *, store_paths, options, timeout):
    """Runs `nix-store --realise` on the given store paths

    https://nix.dev/manual/nix/latest/command-ref/nix-store/realise

    Args:
      rctx: The repository context.
      store_paths: Paths to realise.
      options: Command-line options, e.g. `["--keep-going"]`.
      timeout: Timeout in seconds.

    Returns:
      The result of `rctx.execute`.
    """
    return _run_for_paths(
        rctx,
        args = ["--realise"] + options,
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
