"""Helpers that run `nix`."""

visibility([
    "//private/bazel_wrapper",
    "//private/flake",
    "//private/nix_packages",
    "//private/remote_cache",
])

# Timeouts for `nix` commands that fetch the inputs of a flake, e.g. nixpkgs.
EVAL_TIMEOUT_SECONDS = 10 * 60
METADATA_TIMEOUT_SECONDS = 10 * 60

def execute(ctx, command, *, timeout, stdin = None):
    """Runs a command, optionally with a file as standard input

    Args:
      ctx: A module or repository context.
      command: The command and its arguments.
      timeout: Timeout in seconds.
      stdin: File to read as standard input, or `None` for no input.

    Returns:
      The result of `ctx.execute`.
    """
    if stdin != None:
        # ctx.execute has no stdin parameter. Bash takes the file as $0 and
        # passes the remaining arguments to the command without interpreting
        # them.
        bash = ctx.which("bash")
        if not bash:
            fail("'bash' not found on the PATH")
        command = [bash, "-c", 'exec "$@" < "$0"', stdin] + command
    return ctx.execute(command, timeout = timeout)

def nix(ctx, args, *, timeout = 600, stdin = None):
    """Runs `nix`.

    Args:
      ctx: A module or repository context.
      args: Arguments to `nix`.
      timeout: Timeout in seconds.
      stdin: File to read as standard input, or `None` for no input.

    Returns:
      The result of `ctx.execute`.
    """
    nix_bin = ctx.which("nix")
    if not nix_bin:
        fail("'nix' not found on the PATH. See https://nixos.org/download/")

    command = [nix_bin, "--extra-experimental-features", "nix-command flakes"] + args
    return execute(ctx, command, timeout = timeout, stdin = stdin)

def nix_config_options(nix_config):
    """Returns the arguments of `nix` that set Nix settings.

    Args:
      nix_config: A dict of Nix settings, e.g. `{"max-jobs": "4"}`.

    Returns:
      `--option <name> <value>` for each setting.
    """
    options = []
    for name, value in sorted(nix_config.items()):
        options.extend(["--option", name, value])
    return options

def require_cache_fetch(rctx):
    """Returns whether `SKYFLAKE_REQUIRE_CACHE_FETCH` has a nonempty value

    Pass the result as `no_build` to `nix_build`. Nix can still reuse local
    store paths and fetch missing paths from a binary cache.

    Args:
      rctx: The repository context.

    Returns:
      `True` if the variable is set to a nonempty value.
    """

    # Bazel doesn't record a variable read from `rctx.os.environ` as an input
    # of the repository, unlike `rctx.getenv`.
    return bool(rctx.os.environ.get("SKYFLAKE_REQUIRE_CACHE_FETCH"))

def nix_build(rctx, *, installable, nix_config, timeout, out_link = None, no_build = False):
    """Runs [`nix build`](https://nix.dev/manual/nix/latest/command-ref/new-cli/nix3-build).

    Args:
      rctx: The repository context.
      installable: A flake output, e.g. `path:/path/to/flake#zlib^dev`, or a
        store path.
      nix_config: Map of Nix settings.
      timeout: Timeout in seconds.
      out_link: Prefix for the symlinks to the build results, as for `nix
        build --out-link`. A symlink keeps Nix from garbage collecting the
        output. If `None`, creates no symlinks.
      no_build: Whether to fail instead of building a derivation, locally or
        on a remote builder. Nix still substitutes store paths from a binary
        cache.

    Returns:
      The result of `rctx.execute`.
    """

    # `--max-jobs 0` and `--builders ""` come after the Nix settings, so that
    # they override the `max-jobs` and `builders` settings.
    return nix(
        rctx,
        ["build"] +
        (["--out-link", out_link] if out_link else ["--no-link"]) +
        nix_config_options(nix_config) +
        (["--max-jobs", "0", "--builders", ""] if no_build else []) +
        [installable],
        timeout = timeout,
    )

def last_line(stderr):
    """Returns the error in the stderr of `nix`.

    Args:
      stderr: The stderr of `nix`.

    Returns:
      The last line of `stderr`. Earlier lines are usually warnings, e.g. about
      untrusted substituters.
    """
    return (stderr.strip().splitlines() or [""])[-1]
