"""Declares a NAR index that maps each store path to the flakes that can build it

In `@skyflake_nar_index//:build_info.json`, `store_paths[path]` lists the
`build_info.json` labels of the flakes whose package build closures contain
the full store path `path`. For each label, `flakes[label]` holds the
corresponding build configuration.

`nix_packages` declares the package build closure repositories. A separate
extension reads them because an extension can't read its own repositories.
"""

load(
    ":package_build_closure_repo.bzl",
    "BUILD_INFO_JSON",
    "PACKAGE_BUILD_CLOSURES_TXT",
    "PACKAGE_BUILD_CLOSURE_INDEX_REPO",
)

_PACKAGE_BUILD_CLOSURE_INDEX = Label("@{}//:{}".format(
    PACKAGE_BUILD_CLOSURE_INDEX_REPO,
    PACKAGE_BUILD_CLOSURES_TXT,
))

def _nar_index_impl(rctx):
    flakes = {}
    store_paths = {}

    # Keep candidate order independent of the order of flake declarations.
    for label, paths in sorted(rctx.attr.closures.items()):
        # Embed each configuration so a NAR repository only needs to read
        # the index. In Bazel 8.9, resolving a closure label records a
        # dependency on the closure repository even with watch = "no".
        # getPathFromLabel calls recordRepoDependency here:
        # https://github.com/bazelbuild/bazel/blob/8.9.0/src/main/java/com/google/devtools/build/lib/bazel/repository/starlark/StarlarkBaseExternalContext.java#L2327-L2340
        # Bazel tracks the repository's existence separately from its contents:
        # https://github.com/bazelbuild/bazel/blob/8.9.0/src/main/java/com/google/devtools/build/lib/rules/repository/RepoRecordedInput.java#L864-L869
        flakes[label] = json.decode(rctx.read(Label(label)))
        for path in paths:
            store_paths.setdefault(path, []).append(label)

    rctx.file(
        BUILD_INFO_JSON,
        json.encode_indent({
            "flakes": flakes,
            "store_paths": store_paths,
        }, indent = "  ") + "\n",
        executable = False,
    )
    rctx.file(
        "BUILD.bazel",
        "exports_files({})\n".format(repr([BUILD_INFO_JSON])),
        executable = False,
    )
    if hasattr(rctx, "repo_metadata"):
        return rctx.repo_metadata(reproducible = True)
    return None

_nar_index_repo = repository_rule(
    implementation = _nar_index_impl,
    attrs = {
        "closures": attr.string_list_dict(
            mandatory = True,
            doc = "Store paths in each closure, keyed by the canonical label " +
                  "of its `build_info.json`.",
        ),
    },
    doc = (
        "Writes `build_info.json` with each flake's build configuration " +
        "and the labels of all applicable configurations for each store path."
    ),
)

def _nix_nars_impl(mctx):
    closures = {}
    for line in mctx.read(_PACKAGE_BUILD_CLOSURE_INDEX).splitlines():
        store_paths = Label(line)
        build_info = store_paths.same_package_label(BUILD_INFO_JSON)
        closures[str(build_info)] = mctx.read(store_paths).splitlines()

    _nar_index_repo(
        name = "skyflake_nar_index",
        closures = closures,
    )
    return mctx.extension_metadata(reproducible = True)

nix_nars = module_extension(
    implementation = _nix_nars_impl,
    doc = "Declares `@skyflake_nar_index` to index build configurations by store path.",
)
