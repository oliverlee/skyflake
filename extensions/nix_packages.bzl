"""Module extension that provides the packages of a Nix flake as repositories.

`MODULE.bazel`:

```starlark
nix_packages = use_extension("@skyflake//extensions:nix_packages.bzl", "nix_packages")
nix_packages.flake(
    name = "nixpkgs",
    flake_file = "//tools:nix/flake.nix",
)
nix_packages.package(
    name = "hello",
    binaries = ["hello"],
    flake = "nixpkgs",
)
use_repo(nix_packages, "nixpkgs")
```

`tools/nix/flake.nix`:

```nix
{
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
    in
    {
      packages = nixpkgs.lib.genAttrs systems (system: {
        inherit (nixpkgs.legacyPackages.${system}) hello zlib;
      });
    };
}
```

[`example/nix_packages`] is a module that uses the extension.

`@nixpkgs` is the hub repository of the flake, and `@nixpkgs//hello` is a
`native_binary` of `bin/hello` in the `hello` package of the flake. Each package
is a repository of its own, fetched only when one of its targets is used. The
hub repository aliases its targets with [`alias`].

Each `package` tag must refer to a `flake` or `inline_flake` declared in the
same module. The extension checks these references before evaluating any
flakes.

Every file in the flake directory, e.g. a `BUILD.bazel` file next to
`flake.nix`, is part of the flake. Every package must evaluate for every system
listed by the flake.

The name of a flake is the name of its hub repository and must be unique across
the modules that use the extension. A module can give its repositories their own
namespace with `use_extension(..., isolate = True)` and
`--experimental_isolated_extension_usages`.

## Outputs

nixpkgs splits most libraries into several outputs, e.g. headers in `dev` and
shared libraries in `out`. Like `nix build`, the contents of `out` are at the
repository root, and every other output is a directory named after it.

## Custom targets

For targets other than binaries, e.g. libraries, specify the `BUILD` file
content of a package with `build_file_content`, and list the targets for the
hub repository to alias in `targets`. To load rulesets in `build_file_content`,
e.g. `rules_cc`, inject them into the extension with [`inject_repo`]. Only the
root module can use `inject_repo`.

```starlark
nix_packages.package(
    name = "zlib",
    build_file_content = \"\"\"
load("@rules_cc//cc:cc_library.bzl", "cc_library")

cc_library(
    name = "zlib",
    srcs = glob(["lib/libz.*"]),
    hdrs = glob(["dev/include/*.h"]),
    includes = ["dev/include"],
    visibility = ["//visibility:public"],
)
\"\"\",
    flake = "nixpkgs",
    outputs = [
        "out",
        "dev",
    ],
    targets = ["zlib"],
)
inject_repo(nix_packages, "rules_cc")
```

`@nixpkgs//zlib` is the `cc_library`.

## Repository names

`repo_name` names the repository of a package for `use_repo`. The hub
repository still aliases `targets`, which may then be empty. Like the name of a
flake, `repo_name` must be unique across the modules that use the extension.

```starlark
nix_packages.package(
    name = "zlib",
    build_file_content = ...,  # same as above
    flake = "nixpkgs",
    outputs = [
        "out",
        "dev",
    ],
    repo_name = "zlib",
)
use_repo(nix_packages, "zlib")
```

`@zlib` is the `cc_library`.

## Inline flakes

`inline_flake` declares a flake from flake inputs and a list of packages in
`MODULE.bazel`, without a `flake.nix`:

```starlark
nix_packages.inline_flake(
    name = "nixpkgs",
    inputs = {"nixpkgs": "github:NixOS/nixpkgs/<commit>"},
    packages = {
        "diffutils": [
            "cmp",
            "diff",
        ],
        "hello": ["hello"],
    },
)
use_repo(nix_packages, "nixpkgs")
```

`@nixpkgs//hello` is a `native_binary` of `bin/hello` in the `hello` package,
and `@nixpkgs//diffutils:cmp` of `bin/cmp` in the `diffutils` package.

A key of `packages` is a package entry, like the installable of
`nix build <input>#<attribute path>`:

- `mytools#formatter` is the package `formatter` of the input `mytools`.
- An entry without `#`, e.g. `hello`, is a package of the `nixpkgs` input. An
  entry without `#` and without a `nixpkgs` input is an error.
- Like `nix build`, the extension looks up the attribute path in
  `packages.<system>` of the input, then in `legacyPackages.<system>`. The path
  may have dots, e.g. `python3Packages.black`.
- The package in the hub repository is named after the last attribute of the
  path, e.g. `@nixpkgs//black` for `python3Packages.black`. Two entries with the
  same last attribute are an error.

A `package` tag can name an `inline_flake` tag in `flake`. Its `package` is then
a package entry, and defaults to `name`. A `package` tag declares a package with
another name, e.g. after a collision, or a package with custom targets:

```starlark
nix_packages.package(
    name = "black_mytools",
    binaries = ["black"],
    flake = "nixpkgs",
    package = "mytools#black",
)
```

`@nixpkgs//black_mytools:black` is `bin/black` of `black` of the input
`mytools`.

Each input must pin a commit, e.g. `github:NixOS/nixpkgs/<commit>`. If an
input has inputs of its own, its `flake.lock` must lock all of them. Otherwise,
a package built from the flake may use other versions of those inputs than the
recorded store paths.

`DEFAULT_SYSTEMS` in `@skyflake//extensions:nix_packages.bzl` is the default of
`systems`.

For anything beyond a list of packages, e.g. an overlay or `config`, use a
`flake` tag.

## Lockfile

The extension evaluates the flake ahead of time and saves the store path of each
package for each system in `MODULE.bazel.lock`. Builds on other machines fetch
the saved store paths without evaluating the flake. If the store paths are
missing, e.g. without a lockfile, or stale after a change to the flake directory
or to an `inline_flake` tag, the extension evaluates the flake again. With
`--lockfile_mode=update`, the default, Bazel saves the new store paths in the
lockfile. With `--lockfile_mode=error`, e.g. in CI, Bazel fails instead.

By default, a package repository builds an output from the flake if its
recorded store path is stale or Nix can't fetch it.

## Remote cache

Set `bazel_remote_cache = "skip_signature_check"` on a `flake` tag to import
Nix archives (NARs) from Bazel's remote cache. This requires Bazel 8.8 or later.
Inline flakes and floating content-addressed outputs are unsupported.

Configure `--remote_cache` and add this startup option to `.bazelrc`.

```bazelrc
startup --experimental_remote_repo_contents_cache
```

This mode assumes a trusted Nix user and trusted Bazel cache writers.
A cache writer can replace both a NAR and its metadata. Importing that
path affects the machine's shared Nix store, including other projects and
profiles. Nix ignores `--no-check-sigs` for untrusted daemon clients.

Nix first looks for the output in the local store and its configured
substituters. If that fails, Skyflake requests the output's NAR repository
from Bazel and reads the output's runtime closure. Nix tries to fetch missing
runtime dependencies from the configured substituters without building them.
Nix applies its usual signature checks to these downloads.

Skyflake rechecks the local store afterwards, even if the fetch failed,
and requests NARs from Bazel only for paths that are still missing.

On a cache hit, Bazel downloads the NAR repository. On a miss, the repository
rule asks Nix to restore the path and exports its NAR. This can trigger a
build unless `SKYFLAKE_REQUIRE_CACHE_FETCH=1` is set. If Bazel can't fetch
the repository, the package repository fails.

Skyflake links the archives into a temporary binary cache and runs `nix copy`.
The unpacked paths and their uncompressed NARs both occupy disk space.
A successful import counts as a cache fetch for `SKYFLAKE_REQUIRE_CACHE_FETCH`.
If the import fails, Skyflake tries to build the output from the flake
unless builds are disabled. Set `--repo_env=SKYFLAKE_VERBOSE=1` to see
substituter and import errors.

## Requirements

- `nix` must be on the `PATH`, with the `nix-command` and `flakes` features.
- Remote execution requires the store paths on the executors. Nix executables
  load other store paths, e.g. glibc. These store paths aren't inputs of the
  actions.

## Environment variables

- With `--repo_env=SKYFLAKE_VERBOSE=1`, each repository prints whether it
  fetches or builds each output, e.g. the binary cache that Nix copies a store
  path from, or why the store path can't be fetched.
- With `--repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1`, package and NAR repositories
  can reuse paths in the local Nix store or fetch them from a binary cache.
  They fail if Nix needs to build a missing path locally or on a remote builder.

[`alias`]: https://bazel.build/reference/be/general#alias
[`example/nix_packages`]: ../../example/nix_packages
[`inject_repo`]: https://bazel.build/rules/lib/globals/module#inject_repo
"""

load("//private:extension_metadata.bzl", "extension_metadata")
load(
    "//private/flake:tag_attrs.bzl",
    "FLAKE_ATTRS",
    "INLINE_FLAKE_ATTRS",
    _DEFAULT_SYSTEMS = "DEFAULT_SYSTEMS",
)
load(
    "//private/nix_packages:flake.bzl",
    "flake_state_from_tag",
    "inline_flake_state_from_tag",
    "inline_packages_of",
)
load("//private/nix_packages:flake_package_repo.bzl", "flake_package_repo")
load(
    "//private/nix_packages:hub_repo.bzl",
    "hub_repo",
    "hub_targets_for_package",
)
load(
    "//private/remote_cache:package_build_closure_repo.bzl",
    "PACKAGE_BUILD_CLOSURE_INDEX_REPO",
    "package_build_closure_index_repo",
    "package_build_closure_repo",
)

DEFAULT_SYSTEMS = _DEFAULT_SYSTEMS

_NIX_PACKAGES_FLAKE_ATTRS = {
    "name": attr.string(
        mandatory = True,
        doc = "Name of the hub repository. `package` tags in this module " +
              "refer to the flake by this name.",
    ),
    "build_timeout": attr.int(
        default = 30 * 60,
        doc = "Timeout in seconds to build an output from the flake",
    ),
    "fetch_timeout": attr.int(
        default = 10 * 60,
        doc = "Timeout in seconds per Nix command when fetching an output",
    ),
}

_flake = tag_class(
    attrs = FLAKE_ATTRS | _NIX_PACKAGES_FLAKE_ATTRS | {
        "bazel_remote_cache": attr.string(
            default = "off",
            values = ["off", "skip_signature_check"],
            doc = "Set `skip_signature_check` to import NARs from Bazel's " +
                  "remote cache without checking signatures. Bazel 8.8+ only.",
        ),
    },
    doc = "Declares a flake",
)

_inline_flake = tag_class(
    attrs = INLINE_FLAKE_ATTRS | _NIX_PACKAGES_FLAKE_ATTRS | {
        "packages": attr.string_list_dict(
            doc = "Executables in `bin/` of each package, by package entry. " +
                  "Each executable is a `native_binary` target of the " +
                  "package in the hub repository.",
        ),
    },
    doc = "Declares a flake of packages from flake inputs",
)

_package = tag_class(
    attrs = {
        "name": attr.string(
            mandatory = True,
            doc = "Name of the package in the hub repository",
        ),
        "binaries": attr.string_list(
            doc = "Executables in `bin/` of the `out` output. Each one is " +
                  "a `native_binary` target with the name of the " +
                  "executable.",
        ),
        "build_file_content": attr.string(
            doc = "Content of the `BUILD.bazel` file of the repository, " +
                  "instead of the `binaries` targets",
        ),
        "flake": attr.string(
            mandatory = True,
            doc = "Name of a `flake` or `inline_flake` tag in this module",
        ),
        "outputs": attr.string_list(
            default = ["out"],
            doc = "Outputs of the package, e.g. `dev` for the headers of a " +
                  "library. The contents of `out` are at the root of the " +
                  "repository, and every other output is a directory named " +
                  "after it, e.g. `lib/libz.so` of `out` and " +
                  "`dev/include/zlib.h` of `dev`.",
        ),
        "package": attr.string(
            doc = "Name of the package in the `packages` output of the " +
                  "flake, or a package entry for an `inline_flake` tag. " +
                  "Defaults to `name`.",
        ),
        "repo_name": attr.string(
            doc = "Name of the repository of the package, for `use_repo`. " +
                  "Defaults to `<flake>__<name>`. The hub repository still " +
                  "aliases `targets`, which may then be empty with " +
                  "`build_file_content`.",
        ),
        "targets": attr.string_list(
            doc = "Targets of `build_file_content` that the hub repository " +
                  "aliases. Required with `build_file_content`, unless " +
                  "`repo_name` is set.",
        ),
    },
    doc = (
        "Declares a package of a flake, whose targets are in the hub " +
        "repository of the flake, e.g. `@<flake>//<name>`"
    ),
)

_PACKAGE_BUILD_CLOSURE_REPO_PREFIX = "skyflake_package_build_closure__"

def _claim_flake_repositories(repo_owners, module):
    """Checks and claims the repository names of a module's flake tags."""
    flake_tags = module.tags.flake + module.tags.inline_flake
    flake_names = {}
    for tag in flake_tags:
        if tag.name in flake_names:
            fail("module '{module}' declares flake '{flake}' more than once".format(
                module = module.name,
                flake = tag.name,
            ))
        flake_names[tag.name] = True

    # Modules share one repository namespace unless the extension usage
    # is isolated with `use_extension(..., isolate = True)`.
    for tag in flake_tags:
        if tag.name in repo_owners:
            fail((
                "modules '{first}' and '{second}' both declare flake repository " +
                "'{repository}'. To use this name in multiple modules, set " +
                "'isolate = True' in 'use_extension' and enable " +
                "'--experimental_isolated_extension_usages'."
            ).format(
                first = repo_owners[tag.name],
                second = module.name,
                repository = tag.name,
            ))
        repo_owners[tag.name] = module.name

def _check_unique_packages(packages):
    """Fails if a module declares a package name more than once per flake."""
    names = {}
    for package in packages:
        if package.flake not in names:
            names[package.flake] = {}
        flake_names = names[package.flake]
        if package.name in flake_names:
            fail((
                "inline flake '{flake}' has packages '{package_a}' and " +
                "'{package_b}', both named '{package_name}'"
            ).format(
                flake = package.flake,
                package_a = flake_names[package.name],
                package_b = package.package,
                package_name = package.name,
            ))
        flake_names[package.name] = package.package

def _group_packages(module, packages):
    """Groups a module's packages by their declared flake.

     Fails if a package references a flake not declared by the module.

     Args:
       module: The module whose flake declarations are used for grouping.
       packages: The module's `package` tags and stand-in tags.

     Returns:
       A mapping from each declared flake name to its packages. Flakes with
       no packages are included with an empty list.
     """
    mapping = {
        tag.name: []
        for tag in module.tags.flake + module.tags.inline_flake
    }
    for package in packages:
        if package.flake not in mapping:
            fail("module '{module}' does not declare flake '{flake}'".format(
                module = module.name,
                flake = package.flake,
            ))
        mapping[package.flake].append(package)
    return mapping

def _claim_package_repository(repo_owners, module, flakes, package):
    """Determines and claims a package's repository name.

    Fails if the repository name conflicts with a flake hub repository or
    has already been claimed by this or another module.

    Args:
      repo_owners: Mapping of claimed repository names to their owning modules.
      module: The module declaring the package.
      flakes: The module's flake states, keyed by flake name.
      package: A `package` tag or a stand-in tag.

    Returns:
      The package's repository name, using `repo_name` if specified or
      `{flake}__{package}` otherwise.
    """
    repo = package.repo_name or "{flake}__{package}".format(
        flake = package.flake,
        package = package.name,
    )
    if repo in flakes:
        fail((
            "package '{package}' repository '{repository}' conflicts " +
            "with a flake hub repository of the same name"
        ).format(
            package = package.name,
            repository = repo,
        ))
    if repo in repo_owners:
        if repo_owners[repo] == module.name:
            fail("module '{module}' assigns repository name '{repository}' more than once".format(
                module = module.name,
                repository = repo,
            ))
        else:
            fail((
                "modules '{first}' and '{second}' both claim repository " +
                "'{repository}'. To use this name in multiple modules, set " +
                "'isolate = True' in 'use_extension' and enable " +
                "'--experimental_isolated_extension_usages'."
            ).format(
                first = repo_owners[repo],
                second = module.name,
                repository = repo,
            ))
    repo_owners[repo] = module.name
    return repo

def _nix_packages_impl(mctx):
    previous_facts = getattr(mctx, "facts", None)
    facts = {}

    repo_owners = {}
    package_build_closures = []
    for module in mctx.modules:
        _claim_flake_repositories(repo_owners, module)
        packages = module.tags.package + inline_packages_of(module.tags.inline_flake)
        _check_unique_packages(packages)
        packages_for = _group_packages(module, packages)

        flakes = {}
        for tag in module.tags.flake:
            flakes[tag.name] = flake_state_from_tag(
                mctx,
                tag = tag,
                packages = packages_for[tag.name],
                facts = previous_facts or {},
            )

        for tag in module.tags.inline_flake:
            flakes[tag.name] = inline_flake_state_from_tag(
                mctx,
                tag = tag,
                packages = packages_for[tag.name],
                facts = previous_facts or {},
            )

        for name, flake in flakes.items():
            facts[flake.manifest["hash"]] = flake.manifest

            for package in flake.packages:
                repo = _claim_package_repository(repo_owners, module, flakes, package)
                flake.repos[package.name] = repo
                flake.targets[package.name] = hub_targets_for_package(module, package)

                flake_package_repo(
                    name = repo,
                    flake = flake,
                    package = package,
                )

            hub_repo(
                name = name,
                repos = flake.repos,
                targets = flake.targets,
            )

            if flake.bazel_remote_cache != "off":
                package_build_closures.append(package_build_closure_repo(
                    name = _PACKAGE_BUILD_CLOSURE_REPO_PREFIX + name,
                    flake = flake,
                ))

    package_build_closure_index_repo(
        name = PACKAGE_BUILD_CLOSURE_INDEX_REPO,
        package_build_closures = package_build_closures,
    )

    return extension_metadata(mctx, facts = facts)

nix_packages = module_extension(
    implementation = _nix_packages_impl,
    tag_classes = {
        "flake": _flake,
        "inline_flake": _inline_flake,
        "package": _package,
    },
    doc = (
        "Fetches the packages of Nix flakes from their store paths, and " +
        "builds a package from its flake if its store path is stale or can't " +
        "be fetched"
    ),
)
