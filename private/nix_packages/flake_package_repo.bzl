"""Repository rule that fetches or builds the outputs of a package of a flake."""

load("//private/flake:nix_command.bzl", "last_line", "nix", "nix_build", "nix_config_options", "require_cache_fetch")
load("//private/flake:nix_store_command.bzl", "nix_store_missing_paths", "nix_store_realise")
load("//private/flake:repo_attrs.bzl", "PACKAGE_BUILD_REPO_ATTRS")
load("//private/flake:store_path.bzl", "store_path_hash")
load(":package.bzl", "package_build_file_content", "package_fetch_paths")

visibility(["//extensions"])

_FLAKE_MANIFEST_NIX = Label("//private/flake:flake_manifest.nix")

# `--repo_env=SKYFLAKE_VERBOSE=1` prints whether each output is fetched or
# built, e.g. the binary cache that Nix copies a store path from.
_VERBOSE = "SKYFLAKE_VERBOSE"

# The repository reads `SKYFLAKE_VERBOSE` from `rctx.os.environ`, which Bazel
# doesn't record as an input of the repository, unlike `rctx.getenv`.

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

def _exit_message(command, result, *, timeout):
    """Returns the command's exit code and the configured fetch timeout"""
    message = "'{command}' exited with code {code} (fetch timeout {timeout} s)"
    return message.format(
        command = command,
        code = result.return_code,
        timeout = timeout,
    )

def _fetch_error(command, result, *, timeout):
    """Returns a nonempty reason for a failed Nix command

    The caller uses the reason to decide whether to try a build.

    Args:
      command: Name of the command that failed.
      result: The failed command's execution result.
      timeout: Configured fetch timeout in seconds.

    Returns:
      The last line of stderr, or the command, exit code and configured
      timeout if stderr is empty.
    """
    return last_line(result.stderr) or _exit_message(
        command,
        result,
        timeout = timeout,
    )

def _fetch(rctx, *, store_path, out_link, verbose):
    """Links a store path, fetching it from a Nix binary cache if needed

    Args:
      rctx: The repository context.
      store_path: The recorded store path of one package output.
      out_link: Path of the link that keeps the output alive in the Nix store.
      verbose: Whether to print the output of `nix build`.

    Returns:
      The reason the fetch failed, or `None`.
    """
    fetched = nix_build(
        rctx,
        installable = store_path,
        nix_config = rctx.attr.nix_config,
        timeout = rctx.attr.fetch_timeout,
        out_link = out_link,
    )
    if fetched.return_code != 0:
        return _fetch_error("nix build", fetched, timeout = rctx.attr.fetch_timeout)
    if verbose:
        # buildifier: disable=print
        print("fetched '{store_path}':\n{stderr}".format(
            store_path = store_path,
            stderr = fetched.stderr,
        ))
    return None

_NAR_INDEX = Label("@skyflake_nar_index//:nars.txt")

def _narinfo_path(rctx, *, nars, store_path):
    """Finds a store path's .narinfo file, fetching its repository if needed

    Every path in the runtime closure must have an index entry. A missing
    entry or a failed repository fetch stops the package fetch.

    Args:
      rctx: The repository context.
      nars: Map from store path hashes to canonical .narinfo labels.
      store_path: The full Nix store path of the output or a runtime dependency.

    Returns:
      The path to the .narinfo file in the NAR repository.
    """
    hash = store_path_hash(store_path)
    if hash not in nars:
        message = "[SKYFLAKE INVARIANT] Store path '{path}' is missing from '{index}'."
        fail(message.format(path = store_path, index = _NAR_INDEX))

    return rctx.path(Label(nars[hash]))

def _substitute_dependencies(rctx, *, dependencies, options, verbose):
    """Fetches available runtime dependencies without building them

    https://nix.dev/manual/nix/latest/command-ref/nix-store/realise

    `--ignore-unknown` skips paths with no substitute, and a failed download
    can leave other paths in the store. This function doesn't report which
    paths it fetched, so callers must check the store again.

    Args:
      rctx: The repository context.
      dependencies: Store paths missing from the local Nix store.
      options: Nix options from the flake's `nix_config`.
      verbose: Whether to print Nix's errors and other output.
    """
    result = nix_store_realise(
        rctx,
        store_paths = dependencies,
        options = ["--ignore-unknown"] + options +
                  ["--max-jobs", "0", "--builders", "", "--keep-going"],
        timeout = rctx.attr.fetch_timeout,
    )
    if not verbose:
        return
    if result.return_code != 0:
        message = (
            "could not fetch all runtime dependencies from Nix substituters, " +
            "{exit}:\n{stderr}"
        )

        # buildifier: disable=print
        print(message.format(
            exit = _exit_message(
                "nix-store --realise",
                result,
                timeout = rctx.attr.fetch_timeout,
            ),
            stderr = result.stderr,
        ))
    elif result.stderr:
        # buildifier: disable=print
        print(result.stderr)

def _missing_paths(rctx, *, store_paths, options):
    """Returns the missing paths and no error, or None and a fetch error"""
    missing, error = nix_store_missing_paths(
        rctx,
        store_paths = store_paths,
        options = options,
        timeout = rctx.attr.fetch_timeout,
    )
    if error != None:
        return None, _fetch_error(
            "nix-store --check-validity --print-invalid",
            error,
            timeout = rctx.attr.fetch_timeout,
        )
    return missing, None

def _make_import_cache(rctx, *, nars, missing_paths):
    """Creates a temporary Nix binary cache for one package output

    `nix copy --from` reads from a single cache. The directory contains
    `nix-cache-info` and symlinks to the .narinfo and NAR files in the
    individual Bazel repositories.

    Args:
      rctx: The repository context.
      nars: Map from store path hashes to canonical .narinfo labels.
      missing_paths: All paths in the output's runtime closure that are
        missing from the local Nix store.

    Returns:
      The path to the cache directory. The caller must delete it after
      `nix copy` returns, even if the copy fails. The next output reuses
      the same directory name.
    """
    cache = rctx.path("skyflake/import-cache")
    rctx.file(
        cache.get_child("nix-cache-info"),
        "StoreDir: /nix/store\n",
        executable = False,
    )
    archives = {}
    for path in missing_paths:
        narinfo = _narinfo_path(rctx, nars = nars, store_path = path)
        fields = rctx.read(narinfo, watch = "no").splitlines()
        url = [
            line.removeprefix("URL: ")
            for line in fields
            if line.startswith("URL: ")
        ][0]
        rctx.symlink(narinfo, cache.get_child(narinfo.basename))

        # Store paths with identical files share one NAR URL.
        if url not in archives:
            rctx.symlink(narinfo.dirname.get_child(url), cache.get_child(url))
            archives[url] = None
    return cache

def _import(rctx, *, store_path, out_link, verbose):
    """Imports an output from Bazel and fetches its runtime dependencies

    Args:
      rctx: The repository context.
      store_path: The recorded store path that Nix couldn't fetch.
      out_link: Path of the link that keeps the output alive in the Nix store.
      verbose: Whether to print substitution diagnostics and the output of
        the final `nix build`.

    Returns:
      `None` once Nix has linked the output, or a reason to try building
      from the flake if the validity check, copy or link fails. A missing
      index entry or a failed Bazel repository fetch stops the rule before
      it can try a build.
    """
    index = rctx.read(_NAR_INDEX, watch = "no")
    nars = dict([line.split(" ", 1) for line in index.splitlines()])

    # Resolving the label fetches the output's NAR repository. On a Bazel
    # cache miss, that can restore the output and its runtime closure.
    repo = _narinfo_path(rctx, nars = nars, store_path = store_path).dirname
    closure = rctx.read(repo.get_child("runtime_closure.txt"), watch = "no")
    options = nix_config_options(rctx.attr.nix_config)
    missing_paths, error = _missing_paths(
        rctx,
        store_paths = closure.splitlines(),
        options = options,
    )
    if error != None:
        return error

    # `_import` is only called if `_fetch` couldn't get `store_path`, so
    # there's no need to check the substituters for it again.
    dependencies = [path for path in missing_paths if path != store_path]
    if dependencies:
        _substitute_dependencies(
            rctx,
            dependencies = dependencies,
            options = options,
            verbose = verbose,
        )

        # Some downloads may succeed even if others fail.
        missing_paths, error = _missing_paths(
            rctx,
            store_paths = missing_paths,
            options = options,
        )
        if error != None:
            return error

    if missing_paths:
        cache = _make_import_cache(
            rctx,
            nars = nars,
            missing_paths = missing_paths,
        )

        # A recursive copy would look up even locally valid dependencies in
        # the temporary cache. Give Nix all missing paths at once so it can
        # order them by their references. stdin avoids the command-line limit.
        paths_file = cache.get_child("missing-paths.txt")
        rctx.file(
            paths_file,
            "\n".join(missing_paths) + "\n",
            executable = False,
        )
        copied = nix(
            rctx,
            ["copy"] + options +
            ["--from", "file://" + str(cache), "--no-check-sigs", "--no-recursive", "--stdin"],
            stdin = paths_file,
            timeout = rctx.attr.fetch_timeout,
        )
        rctx.delete(cache)
        if copied.return_code != 0:
            return _fetch_error("nix copy", copied, timeout = rctx.attr.fetch_timeout)

    # `nix copy` leaves the output in the store without a garbage collection
    # root. `nix build --out-link` registers the link as a root.
    return _fetch(rctx, store_path = store_path, out_link = out_link, verbose = verbose)

def _build(rctx, *, flake_path, attribute, reason, verbose):
    """Builds an output of the package from the flake.

    If `SKYFLAKE_REQUIRE_CACHE_FETCH` is set, fails instead of building a
    derivation. Nix can still use the output from the local store or
    substitute it from a binary cache.

    Args:
      rctx: The repository context.
      flake_path: Path to the flake directory.
      attribute: Attribute path of the package in the flake, followed by `^`
        and the output, e.g. `zlib^dev`.
      reason: Why the store path wasn't fetched.
      verbose: Whether to print the reason and the output of `nix build`.
    """
    no_build = require_cache_fetch(rctx)
    built = nix_build(
        rctx,
        installable = "path:{}#{}".format(flake_path, attribute),
        nix_config = rctx.attr.nix_config,
        timeout = rctx.attr.build_timeout,
        out_link = _OUT_LINK_PREFIX,
        no_build = no_build,
    )
    if built.return_code != 0 and no_build:
        fail("unable to find the store path of '{attribute}' in a binary cache: {reason}\n{stderr}".format(
            attribute = attribute,
            reason = reason,
            stderr = built.stderr,
        ))
    if built.return_code != 0:
        if verbose:
            # buildifier: disable=print
            print("could not fetch '{attribute}': {reason}".format(
                attribute = attribute,
                reason = reason,
            ))
        fail("failed to build '{attribute}' (build timeout {timeout} s):\n{stderr}".format(
            attribute = attribute,
            timeout = rctx.attr.build_timeout,
            stderr = built.stderr,
        ))
    if verbose:
        # buildifier: disable=print
        print("built '{attribute}' from the flake: {reason}\n{stderr}".format(
            attribute = attribute,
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
        attribute = "{}^{}".format(rctx.attr.package, output)

        # The out link keeps Nix from garbage collecting the store path until
        # the repository is deleted.
        out_link = _OUT_LINK_PREFIX
        if output != "out":
            out_link += "-" + output

        if not recorded.store_paths:
            reason = recorded.reason
        elif output in recorded.store_paths:
            reason = _fetch(
                rctx,
                store_path = recorded.store_paths[output],
                out_link = out_link,
                verbose = verbose,
            )
            if reason and rctx.attr.bazel_remote_cache == "skip_signature_check":
                reason = _import(
                    rctx,
                    store_path = recorded.store_paths[output],
                    out_link = out_link,
                    verbose = verbose,
                )
        else:
            fail((
                "package '{package}' has no output '{output}'. Remove it from " +
                "'outputs'. The package has these outputs:\n\n{available}\n"
            ).format(
                package = rctx.attr.package,
                output = output,
                available = "\n".join(sorted(recorded.store_paths)),
            ))

        if reason:
            _build(
                rctx,
                flake_path = flake_path,
                attribute = attribute,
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
    attrs = PACKAGE_BUILD_REPO_ATTRS | {
        "bazel_remote_cache": attr.string(default = "off"),
        "build_file_content": attr.string(mandatory = True),
        "manifest": attr.string(
            mandatory = True,
            doc = "JSON of the NAR hash of the flake directory and the store " +
                  "paths of the package for each system",
        ),
        "fetch_timeout": attr.int(
            mandatory = True,
            doc = "Timeout in seconds per Nix command when fetching an output",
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
        bazel_remote_cache = flake.bazel_remote_cache,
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
