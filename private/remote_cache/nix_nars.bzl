"""Declares a NAR index and one archive repository per distinct store path

```
nix_packages extension (one closure repo per flake that sets bazel_remote_cache)
│
├─ @skyflake_package_build_closure__<flake>        (one per such flake)
│    store_paths.txt   every store path in the flake's package build closures
│    build_info.json   {build_timeout, flake_file, hash, nix_config, packages}
│
└─ @skyflake_package_build_closure_index           (one)
     package_build_closures.txt   one canonical label per line, e.g. in Bazel 8:
       @@skyflake++nix_packages+skyflake_package_build_closure__test//:store_paths.txt

nix_nars extension
│
├─ @skyflake_nar_index                             (one)
│    build_info.json
│      {"flakes":      {<closure build_info.json label>: <its contents>, ...},
│       "store_paths": {<store path>: [<closure build_info.json label>, ...], ...}}
│
└─ @skyflake_nar__<store-path-hash>                (one per distinct store path)
     <store-path-hash>.narinfo
     nar/<file-hash>.nar
     runtime_closure.txt   the archived path and its transitive references
```

Packages whose build closures contain the same store path share a single
`skyflake_nar__<store-path-hash>` repository. Bazel caches the Nix archive
(NAR) and the list of paths in its runtime closure together. On a cache
miss, `nar_repo` reads the local store. If the path is missing locally,
the rule reads the index to find the flakes that can build it.

For example, a generator builds a tool that refers to a library. The
library refers to a data file. The tool's runtime closure includes the
data file and omits the generator. The hashes below are abbreviated.

```
@skyflake_nar__ccc//:runtime_closure.txt
    /nix/store/aaa-data
    /nix/store/bbb-library
    /nix/store/ccc-tool
```

In `@skyflake_nar_index//:build_info.json`, `store_paths[path]` lists the
`build_info.json` labels of the flakes whose package build closures contain
the full store path `path`. For each label, `flakes[label]` holds the
corresponding build configuration.

`nix_packages` declares the package build closure repositories. A separate
extension reads them because an extension can't read its own repositories.
"""

load(":nar_repo.bzl", "nar_repo", "store_path_hash")
load(
    ":package_build_closure_repo.bzl",
    "BUILD_INFO_JSON",
    "PACKAGE_BUILD_CLOSURES_TXT",
    "PACKAGE_BUILD_CLOSURE_INDEX_REPO",
)

_NAR_REPO_PREFIX = "skyflake_nar__"
_NAR_INDEX_REPO = "skyflake_nar_index"
_NAR_INDEX = "@{repo}//:{file}".format(repo = _NAR_INDEX_REPO, file = BUILD_INFO_JSON)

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
        name = _NAR_INDEX_REPO,
        closures = closures,
    )

    paths = {path: None for closure in closures.values() for path in closure}
    for store_path in sorted(paths):
        nar_repo(
            name = _NAR_REPO_PREFIX + store_path_hash(store_path),
            index = _NAR_INDEX,
            store_path = store_path,
        )
    return mctx.extension_metadata(reproducible = True)

nix_nars = module_extension(
    implementation = _nix_nars_impl,
    doc = "Declares `@skyflake_nar_index` and a NAR repository for each store path in the indexed build closures.",
)
