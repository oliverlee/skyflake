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

A repository builds its package from the flake if the store paths are stale or
can't be fetched from a binary cache.

## Requirements

- `nix` must be on the `PATH`, with the `nix-command` and `flakes` features.
- Remote execution requires the store paths on the executors. Nix executables
  load other store paths, e.g. glibc. These store paths aren't inputs of the
  actions.

## Environment variables

- With `--repo_env=SKYFLAKE_VERBOSE=1`, each repository prints whether it
  fetches or builds each output, e.g. the binary cache that Nix copies a store
  path from, or why the store path can't be fetched.
- With `--repo_env=SKYFLAKE_REQUIRE_CACHE_FETCH=1`, a repository fails
  instead of building an output from the flake, e.g. to require in CI that
  every output is fetched from a binary cache.

[`alias`]: https://bazel.build/reference/be/general#alias
[`example/nix_packages`]: ../../example/nix_packages
[`inject_repo`]: https://bazel.build/rules/lib/globals/module#inject_repo
"""

load("//private:fetch_paths.bzl", "extension_metadata", "fetch_paths_of")
load("//private:flake.bzl", "make_flake")
load("//private:flake_dir.bzl", "flake_dir")
load("//private:flake_package.bzl", "flake_package")
load("//private:flake_tag_attrs.bzl", "NIX_PACKAGES_FLAKE_ATTRS")
load("//private:hub.bzl", "hub")
load("//private:inline_flake.bzl", "inline_flake_tag", "inline_flakes_of", _DEFAULT_SYSTEMS = "DEFAULT_SYSTEMS")

DEFAULT_SYSTEMS = _DEFAULT_SYSTEMS

_flake = tag_class(
    attrs = NIX_PACKAGES_FLAKE_ATTRS | {
        "flake_file": attr.label(
            mandatory = True,
            doc = "`flake.nix` of the flake. Every file in its directory " +
                  "is part of the flake.",
        ),
    },
    doc = "Declares a flake",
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

def _package_fetch_paths(fetch_paths, package):
    """Returns the fetch paths of a flake, reduced to one package.

    Args:
      fetch_paths: The fetch paths of the flake.
      package: Name of the package in the `packages` output of the flake.

    Returns:
      The fetch paths, in the same structure.
    """
    return {
        "hash": fetch_paths["hash"],
        "store_paths": {
            system: {package: packages[package]}
            for system, packages in fetch_paths["store_paths"].items()
            if package in packages
        },
    }

def _build_file_content(package):
    if package.build_file_content:
        return package.build_file_content
    if not package.binaries:
        fail("package {} sets neither binaries nor build_file_content".format(
            package.name,
        ))
    if "out" not in package.outputs:
        fail("package {} sets binaries without the out output".format(
            package.name,
        ))

    return "\n".join(
        ['load("@bazel_skylib//rules:native_binary.bzl", "native_binary")'] +
        [
            """\
native_binary(
    name = "{binary}",
    src = "bin/{binary}",
    out = "{binary}",
    visibility = ["//visibility:public"],
)
            """.format(binary = b)
            for b in package.binaries
        ],
    )

def _targets(module, package):
    """Returns the targets of a package that the hub repository aliases.

    Args:
      module: The module that declares the package.
      package: The `package` tag.

    Returns:
      A list of target names in the root package of the package's repository.
    """
    if not package.build_file_content:
        if package.targets:
            fail((
                "module {} sets `targets` of package {} without " +
                "`build_file_content`"
            ).format(module.name, package.name))
        return package.binaries

    if not package.targets and not package.repo_name:
        fail((
            "module {} sets `build_file_content` of package {} without " +
            "`targets` or `repo_name`"
        ).format(module.name, package.name))
    return package.targets

def _claim(repos, *, module, name):
    """Records the name of a repository that the extension creates.

    Args:
      repos: Module that claims each repository name.
      module: The module that declares the repository.
      name: Name of the repository.
    """

    # The modules that use the extension share one namespace of repositories.
    # A module can give its repositories their own namespace with
    # `use_extension(..., isolate = True)`, which requires
    # `--experimental_isolated_extension_usages`.
    if repos.get(name) == module.name:
        fail("module {} declares repository {} more than once".format(
            module.name,
            name,
        ))
    if name in repos:
        fail("modules {} and {} both declare repository {}".format(
            repos[name],
            module.name,
            name,
        ))
    repos[name] = module.name

def _nix_packages_impl(mctx):
    facts = getattr(mctx, "facts", None)
    recorded = {}

    repos = {}
    for module in mctx.modules:
        flakes = {}
        for flake in module.tags.flake:
            if flake.name in flakes:
                fail("module {} declares flake {} more than once".format(
                    module.name,
                    flake.name,
                ))
            _claim(repos, module = module, name = flake.name)
            flake_dir(flake_file = flake.flake_file)

            hash, fetch_paths = fetch_paths_of(
                mctx,
                flake_file = flake.flake_file,
                facts = facts or {},
            )
            flakes[flake.name] = make_flake(
                tag = flake,
                hash = hash,
                fetch_paths = fetch_paths,
            )

        inline_flake_tags = {}
        for tag in module.tags.inline_flake:
            if tag.name in flakes or tag.name in inline_flake_tags:
                fail("module {module} declares flake {flake} more than once".format(
                    module = module.name,
                    flake = tag.name,
                ))
            _claim(repos, module = module, name = tag.name)
            inline_flake_tags[tag.name] = tag

        inline_flakes, inline_packages = inline_flakes_of(
            mctx,
            tags = inline_flake_tags,
            module = module,
            facts = facts or {},
        )
        flakes.update(inline_flakes)
        for flake in flakes.values():
            recorded[flake.hash] = flake.fetch_paths

        for package in inline_packages + module.tags.package:
            if package.flake not in flakes:
                fail("module {} does not declare flake {}".format(
                    module.name,
                    package.flake,
                ))
            flake = flakes[package.flake]
            if package.name in flake.repos:
                fail("flake {} declares package {} more than once".format(
                    package.flake,
                    package.name,
                ))

            repo = package.repo_name or "{}__{}".format(
                package.flake,
                package.name,
            )
            _claim(repos, module = module, name = repo)
            flake.repos[package.name] = repo
            flake.targets[package.name] = _targets(module, package)

            # A `package` tag that names an `inline_flake` tag has a package
            # entry in `package`, e.g. `mytools#black`. The generated flake
            # names the package by its `name` instead.
            if flake.generated_files:
                flake_package_name = package.name
            else:
                flake_package_name = package.package or package.name
            flake_package(
                name = repo,
                build_file_content = _build_file_content(package),
                build_timeout = flake.tag.build_timeout,
                fetch_paths = json.encode(_package_fetch_paths(flake.fetch_paths, flake_package_name)),
                fetch_timeout = flake.tag.fetch_timeout,
                flake_file = None if flake.generated_files else flake.tag.flake_file,
                inline_flake_files = flake.generated_files or {},
                nix_config = flake.tag.nix_config,
                outputs = package.outputs,
                package = flake_package_name,
            )

        for name, flake in flakes.items():
            hub(
                name = name,
                repos = flake.repos,
                targets = flake.targets,
            )

    return extension_metadata(mctx, facts = facts, recorded = recorded)

nix_packages = module_extension(
    implementation = _nix_packages_impl,
    tag_classes = {
        "flake": _flake,
        "inline_flake": inline_flake_tag,
        "package": _package,
    },
    doc = (
        "Fetches the packages of Nix flakes from their store paths, and " +
        "builds a package from its flake if its store path is stale or can't " +
        "be fetched"
    ),
)
