"""Repository rules for collecting the store paths in flake package build closures"""

load("@bazel_skylib//lib:versions.bzl", "versions")
load("//private/flake:nix_store_command.bzl", "nix_store_query")
load("//private/flake:repo_attrs.bzl", "PACKAGE_BUILD_REPO_ATTRS")
load(":package_build_closure.bzl", "package_derivation_paths")

visibility([
    "//extensions",
    "//private/remote_cache",
])

# `--experimental_remote_repo_contents_cache`, which stores repositories in
# Bazel's remote cache, requires Bazel 8.8
_MINIMUM_BAZEL_VERSION = "8.8.0"

BUILD_INFO_JSON = "build_info.json"
PACKAGE_BUILD_CLOSURE_INDEX_REPO = "skyflake_package_build_closure_index"
PACKAGE_BUILD_CLOSURES_TXT = "package_build_closures.txt"

def _write_lines(rctx, name, lines):
    """Writes `name` with one line per item in `lines`"""
    rctx.file(name, "".join([line + "\n" for line in lines]), executable = False)

def _export_files(rctx, names):
    """Writes a `BUILD.bazel` file that exports `names`"""
    rctx.file(
        "BUILD.bazel",
        "exports_files({})\n".format(repr(names)),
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

    # A machine that fetches `store_paths.txt` from Bazel's remote cache
    # may need to evaluate the flake to obtain the derivations that produce
    # the listed paths. Use the canonical label of `flake.nix` so it can
    # find the flake in its own checkout.
    rctx.file(
        BUILD_INFO_JSON,
        json.encode_indent({
            "build_timeout": rctx.attr.build_timeout,
            "flake_file": str(rctx.attr.flake_file),
            "hash": rctx.attr.flake_hash,
            "nix_config": rctx.attr.nix_config,
            "packages": rctx.attr.packages,
        }, indent = "  ") + "\n",
        executable = False,
    )

    _export_files(rctx, [BUILD_INFO_JSON, "store_paths.txt"])
    return rctx.repo_metadata(reproducible = True)

_package_build_closure_repo = repository_rule(
    implementation = _package_build_closure_impl,
    attrs = PACKAGE_BUILD_REPO_ATTRS | {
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
        "Writes `store_paths.txt` listing source files and derivation outputs " +
        "in the package build closures for each system in the flake. " +
        "Records the flake label, hash, package names, and build settings in " +
        "`build_info.json`. Evaluates the flake without building the packages."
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
        build_timeout = flake.tag.build_timeout,
        flake_file = flake.tag.flake_file,
        flake_hash = flake.manifest["hash"],
        nix_config = flake.tag.nix_config,
        packages = sorted([
            package.package or package.name
            for package in flake.packages
        ]),
    )
    return "@{}//:store_paths.txt".format(name)

def _package_build_closure_index_impl(rctx):
    _write_lines(
        rctx,
        PACKAGE_BUILD_CLOSURES_TXT,
        [str(label) for label in rctx.attr.package_build_closures],
    )
    _export_files(rctx, [PACKAGE_BUILD_CLOSURES_TXT])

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
