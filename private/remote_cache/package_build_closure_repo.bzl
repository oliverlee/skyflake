"""Repository rules for collecting the store paths in flake package build closures"""

load("@bazel_skylib//lib:versions.bzl", "versions")
load("//private/flake:nix_store_command.bzl", "nix_store_query")
load(":package_build_closure.bzl", "package_derivation_paths")

visibility(["//extensions"])

# `--experimental_remote_repo_contents_cache`, which stores repositories in
# Bazel's remote cache, requires Bazel 8.8
_MINIMUM_BAZEL_VERSION = "8.8.0"

def _write_lines(rctx, name, lines):
    """Writes `name` with one line per item in `lines`"""
    rctx.file(name, "".join([line + "\n" for line in lines]), executable = False)
    rctx.file(
        "BUILD.bazel",
        'exports_files(["{}"])\n'.format(name),
        executable = False,
    )

def _package_build_closure_impl(rctx):
    requisites = {
        path: True
        for path in nix_store_query(
            rctx,
            "--requisites",
            package_derivation_paths(
                rctx,
                flake_file = rctx.attr.flake_file,
                hash = rctx.attr.flake_hash,
                packages = rctx.attr.packages,
            ),
        )
    }

    # Query derivations for their outputs. Source files already have the
    # store paths we need.
    derivations = []
    sources = []
    for path in requisites:
        if path.endswith(".drv"):
            derivations.append(path)
        else:
            sources.append(path)

    outputs = nix_store_query(rctx, "--outputs", derivations)

    # A source and a fixed-output derivation can share a store path.
    # For example, `builtins.path` and `fetchzip` produce the same store
    # path given the same name and SHA-256 NAR hash.
    # https://nix.dev/manual/nix/stable/protocols/store-path#historical-note
    store_paths = {path: True for path in sources + outputs}

    _write_lines(rctx, "store_paths.txt", sorted(store_paths))
    return rctx.repo_metadata(reproducible = True)

_package_build_closure_repo = repository_rule(
    implementation = _package_build_closure_impl,
    attrs = {
        "flake_file": attr.label(
            mandatory = True,
            doc = "Label of the flake's `flake.nix`.",
        ),
        "flake_hash": attr.string(
            mandatory = True,
            doc = "Expected NAR hash of the flake. Changes to this hash " +
                  "invalidate the repository.",
        ),
        "packages": attr.string_list(
            mandatory = True,
            doc = "Names of packages in the flake's `packages` output.",
        ),
    },
    doc = (
        "Writes `store_paths.txt`, listing the store paths in the build " +
        "closures of the specified packages for each system in the flake. " +
        "The list includes package outputs, build dependency outputs, and " +
        "source files. Nothing is built."
    ),
)

def package_build_closure_repo(*, name, flake):
    """Declares a repository containing the store paths in a flake's package build closures

    Requires Bazel 8.8 or later.

    Args:
      name: Name of the repository.
      flake: State of the flake, including its tag, NAR hash, and package tags.

    Returns:
      Label of the repository's `store_paths.txt` file.
    """
    if not versions.is_at_least(_MINIMUM_BAZEL_VERSION, versions.get()):
        fail((
            "flake '{flake}' sets 'enable_bazel_remote_cache', which requires " +
            "Bazel {version} or later. Upgrade Bazel, or unset " +
            "'enable_bazel_remote_cache'."
        ).format(
            flake = flake.tag.name,
            version = _MINIMUM_BAZEL_VERSION,
        ))

    _package_build_closure_repo(
        name = name,
        flake_file = flake.tag.flake_file,
        flake_hash = flake.manifest["hash"],
        packages = sorted([
            package.package or package.name
            for package in flake.packages
        ]),
    )
    return "@{}//:store_paths.txt".format(name)

def _package_build_closure_index_impl(rctx):
    _write_lines(
        rctx,
        "package_build_closures.txt",
        [str(label) for label in rctx.attr.package_build_closures],
    )

    if hasattr(rctx, "repo_metadata"):
        return rctx.repo_metadata(reproducible = True)
    return None

package_build_closure_index_repo = repository_rule(
    implementation = _package_build_closure_index_impl,
    attrs = {
        "package_build_closures": attr.label_list(
            mandatory = True,
            doc = "Labels of the `store_paths.txt` files in the package build " +
                  "closure repositories.",
        ),
    },
    doc = (
        "Writes `package_build_closures.txt`, listing the canonical labels of " +
        "the `store_paths.txt` files in the package build closure repositories."
    ),
)
