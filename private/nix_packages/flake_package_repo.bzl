"""Repository rule that fetches or builds the outputs of a package of a flake."""

load("//private/flake:nix_command.bzl", "last_line", "nix", "nix_config_options")
load(":package.bzl", "package_build_file_content", "package_fetch_paths")

visibility(["//extensions"])

_FLAKE_MANIFEST_NIX = Label("//private/flake:flake_manifest.nix")

# `--repo_env=SKYFLAKE_VERBOSE=1` prints whether each output is fetched or
# built, e.g. the binary cache that Nix copies a store path from.
_VERBOSE = "SKYFLAKE_VERBOSE"

# `--repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1` fails instead of building an
# output from the flake, e.g. to require in CI that every output is fetched.
_REQUIRE_CACHE_FETCH = "SKYFLAKE_REQUIRE_CACHE_FETCH"

# The repository reads both variables from `rctx.os.environ`, which Bazel
# doesn't record as inputs of the repository, unlike `rctx.getenv`.

# `nix build --out-link <prefix>` links `out` at `<prefix>` and every other
# output at `<prefix>-<output>`.
_OUT_LINK_PREFIX = "skyflake/out-link"

# Relative path in the repository where the flake generated for an
# `inline_flake` tag is written
_FLAKE_PATH = "skyflake/flake"

# Evaluates to the store path of each output of the package for this system.
# Fails if the store paths are stale.
_STORE_PATHS_EXPR = """
(import {flake_manifest_nix}).storePaths {{
  manifestFile = {manifest_file};
  path = {path};
  package = {package};
}}
"""

def _store_paths(rctx, flake_path):
    """Returns the store path of each output of the package.

    Args:
      rctx: The repository context.
      flake_path: Path to the flake directory.

    Returns:
      `struct(store_paths = {output: store-path}, reason = None)`, or
      `struct(store_paths = {}, reason = why-no-store-paths)`
    """
    manifest_file = rctx.path("skyflake/manifest.json")
    rctx.file(manifest_file, rctx.attr.manifest, executable = False)
    rctx.watch(_FLAKE_MANIFEST_NIX)
    result = nix(rctx, [
        "eval",
        "--impure",
        "--json",
        "--expr",
        _STORE_PATHS_EXPR.format(
            path = json.encode(str(flake_path)),
            manifest_file = json.encode(str(manifest_file)),
            package = json.encode(rctx.attr.package),
            flake_manifest_nix = json.encode(str(rctx.path(_FLAKE_MANIFEST_NIX))),
        ),
    ])
    if result.return_code != 0:
        return struct(store_paths = {}, reason = last_line(result.stderr))
    return struct(store_paths = json.decode(result.stdout), reason = None)

def _fetch(rctx, *, store_path, out_link, verbose):
    """Fetches a store path from a binary cache.

    Args:
      rctx: The repository context.
      store_path: The store path.
      out_link: Path of the out link to create in the repository.
      verbose: Whether to print the output of `nix build`.

    Returns:
      The reason the fetch failed, or `None`.
    """
    fetched = nix(
        rctx,
        ["build", "--out-link", out_link, store_path] + nix_config_options(rctx.attr.nix_config),
        timeout = rctx.attr.fetch_timeout,
    )
    if fetched.return_code != 0:
        # The stderr may be empty, e.g. after a timeout. An empty reason would
        # skip the build.
        return last_line(fetched.stderr) or "'nix build' exited with code {code} (fetch timeout {timeout} s)".format(
            code = fetched.return_code,
            timeout = rctx.attr.fetch_timeout,
        )
    if verbose:
        # buildifier: disable=print
        print("fetched '{store_path}':\n{stderr}".format(
            store_path = store_path,
            stderr = fetched.stderr,
        ))
    return None

def _build(rctx, *, flake_path, installable, reason, verbose):
    """Builds an output of the package from the flake.

    Args:
      rctx: The repository context.
      flake_path: Path to the flake directory.
      installable: The output in the flake, e.g. `zlib^dev`.
      reason: Why the store path wasn't fetched.
      verbose: Whether to print the reason and the output of `nix build`.
    """
    built = nix(
        rctx,
        [
            "build",
            "--out-link",
            _OUT_LINK_PREFIX,
            "path:{}#{}".format(flake_path, installable),
        ] + nix_config_options(rctx.attr.nix_config),
        timeout = rctx.attr.build_timeout,
    )
    if built.return_code != 0:
        fail("failed to build '{installable}' (build timeout {timeout} s):\n{stderr}".format(
            installable = installable,
            timeout = rctx.attr.build_timeout,
            stderr = built.stderr,
        ))
    if verbose:
        # buildifier: disable=print
        print("built '{installable}' from the flake: {reason}\n{stderr}".format(
            installable = installable,
            reason = reason,
            stderr = built.stderr,
        ))

def _flake_package_impl(rctx):
    if bool(rctx.attr.flake_file) == bool(rctx.attr.inline_flake_files):
        fail("set either 'flake_file' or 'inline_flake_files'")

    if rctx.attr.flake_file:
        # A `path:` flake can't use a path with a symlink in it, e.g. a module
        # added with `local_path_override`.
        flake_path = rctx.path(rctx.attr.flake_file).realpath.dirname
        rctx.watch_tree(flake_path)
    else:
        # The files generated by the extension. `_store_paths` checks that the
        # flake directory has the NAR hash recorded in the fetch paths.
        for name, content in rctx.attr.inline_flake_files.items():
            rctx.file(_FLAKE_PATH + "/" + name, content, executable = False)
        flake_path = rctx.path(_FLAKE_PATH + "/flake.nix").realpath.dirname

    verbose = bool(rctx.os.environ.get(_VERBOSE))
    recorded = _store_paths(rctx, flake_path)
    for output in rctx.attr.outputs:
        installable = "{}^{}".format(rctx.attr.package, output)

        # The out link keeps Nix from garbage collecting the store path until
        # the repository is deleted.
        out_link = _OUT_LINK_PREFIX
        if output != "out":
            out_link += "-" + output

        if recorded.reason:
            reason = recorded.reason
        elif output in recorded.store_paths:
            reason = _fetch(
                rctx,
                store_path = recorded.store_paths[output],
                out_link = out_link,
                verbose = verbose,
            )
        else:
            fail("package '{package}' has no output '{output}', only {outputs}".format(
                package = rctx.attr.package,
                output = output,
                outputs = ", ".join(["'{}'".format(name) for name in sorted(recorded.store_paths)]),
            ))

        if reason:
            if rctx.os.environ.get(_REQUIRE_CACHE_FETCH):
                fail("unable to find the store path of '{installable}' in a binary cache: {reason}".format(
                    installable = installable,
                    reason = reason,
                ))
            _build(
                rctx,
                flake_path = flake_path,
                installable = installable,
                reason = reason,
                verbose = verbose,
            )

        store_path = rctx.path(out_link).realpath

        # Like `nix build`, which links `out` as `result` and other outputs
        # as `result-<output>`.
        if output == "out":
            for child in store_path.readdir():
                rctx.symlink(child, child.basename)
        else:
            rctx.symlink(store_path, output)

    rctx.file("BUILD.bazel", rctx.attr.build_file_content, executable = False)

_flake_package_repo = repository_rule(
    implementation = _flake_package_impl,
    attrs = {
        "build_file_content": attr.string(mandatory = True),
        "build_timeout": attr.int(
            mandatory = True,
            doc = "Timeout in seconds of `nix build` from the flake",
        ),
        "manifest": attr.string(
            mandatory = True,
            doc = "JSON of the NAR hash of the flake directory and the store " +
                  "paths of the package for each system",
        ),
        "fetch_timeout": attr.int(
            mandatory = True,
            doc = "Timeout in seconds of `nix build` of a store path",
        ),
        "flake_file": attr.label(
            doc = "`flake.nix` of a `flake` tag. Set either " +
                  "`flake_file` or `inline_flake_files`.",
        ),
        "inline_flake_files": attr.string_dict(
            doc = "`{file-name: content}` of the flake generated for an " +
                  "`inline_flake` tag. Set either `flake_file` or " +
                  "`inline_flake_files`.",
        ),
        "nix_config": attr.string_dict(
            doc = "Nix settings for `nix build`",
        ),
        "outputs": attr.string_list(
            mandatory = True,
            doc = "Outputs of the package. The contents of `out` are at " +
                  "the root of the repository, and every other output is a " +
                  "directory named after it.",
        ),
        "package": attr.string(
            mandatory = True,
            doc = "Name of the package in the `packages` output of the flake",
        ),
    },
    doc = (
        "Symlinks the outputs of a flake package, fetching their store " +
        "paths from a binary cache or building them from the flake"
    ),
)

def flake_package_repo(*, name, flake, package):
    """Declares a repository for one package of a flake.

    Args:
      name: Name of the repository.
      flake: Flake state containing the tag, fetch metadata, and generated files.
      package: Package tag to expose from the flake.
    """
    if flake.generated_files:
        flake_package_name = package.name
    else:
        flake_package_name = package.package or package.name

    _flake_package_repo(
        name = name,
        build_file_content = package_build_file_content(package),
        build_timeout = flake.tag.build_timeout,
        manifest = json.encode(package_fetch_paths(flake.manifest, flake_package_name)),
        fetch_timeout = flake.tag.fetch_timeout,
        flake_file = None if flake.generated_files else flake.tag.flake_file,
        inline_flake_files = flake.generated_files or {},
        nix_config = flake.tag.nix_config,
        outputs = package.outputs,
        package = flake_package_name,
    )
