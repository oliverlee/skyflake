# skyflake

A Bazel module that provides Nix flake packages. [Ahead of time] store
paths[^1] allow Bazel to fetch Nix packages without Nix flake evaluation.[^2]
A package is built from the flake only when its saved store path is stale or
can't be fetched.

```starlark
bazel_dep(name = "skyflake", version = "...")
```

## `nix_packages`

Provides flake packages as Bazel repositories. A `flake` tag declares a flake,
and a `package` tag selects a package from it. Each binary of the package is a
target `@<flake>//<package>:<binary>`.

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

```sh
bazelisk run @nixpkgs//hello
```

An `inline_flake` tag declares a flake in `MODULE.bazel` instead of a
`flake.nix`. `packages` maps each package to its binaries. The generated flake
has no `flake.lock`, so each input must pin a commit.

```starlark
nix_packages.inline_flake(
    name = "tools",
    inputs = {
        "nixpkgs": "github:nixos/nixpkgs/0dc498bfe49baeb18b0f9891e800b53bb2603193",
    },
    packages = {
        "diffutils": ["cmp", "diff"],
        "hello": ["hello"],
    },
)
use_repo(nix_packages, "tools")
```

```sh
bazelisk run @tools//diffutils:diff -- --version
```

## `bazel_wrapper`

Generates a [`tools/bazel`] script that runs Bazel with a hermetic `PATH`
built from flake packages. Actions and repository rules get the same `PATH`,
so every machine uses the same tools. A change to a tool changes the `PATH`
and invalidates cached action results.

`MODULE.bazel`:

```starlark
bazel_wrapper = use_extension(
    "@skyflake//extensions:bazel_wrapper.bzl",
    "bazel_wrapper",
    dev_dependency = True,
)
bazel_wrapper.flake(flake_file = "//tools:nix/bazel-wrapper/flake.nix")
```

`tools/BUILD.bazel`:

```starlark
load("@skyflake//:bazel_wrapper.bzl", "bazel_wrapper")

bazel_wrapper(name = "bazel_wrapper")
```

Generate `tools/bazel`, import the rc file it writes, and keep its output
directory out of Git and Bazel:

```sh
bazelisk run //tools:bazel_wrapper.update
echo 'import %workspace%/.skyflake/bazelrc' >> .bazelrc
echo '/.skyflake' >> .gitignore
echo '.skyflake' >> .bazelignore
```

An `inline_flake` tag lists the tools in `MODULE.bazel` instead of a
`flake.nix`.

```starlark
bazel_wrapper.inline_flake(
    bash_as_shell_executable = True,
    inputs = {
        "nixpkgs": "github:nixos/nixpkgs/0dc498bfe49baeb18b0f9891e800b53bb2603193",
    },
    packages = [
        "bash",
        "coreutils",
        "findutils",
        "gawk",
        "gnugrep",
        "gnused",
        "nix",
    ],
)
```

`tools/bazel` reads the tools from `MODULE.bazel.lock`. In a new project, the
lockfile doesn't list the tools yet and `tools/bazel` fails. Update the
lockfile once without the wrapper, using the host `PATH`:

```sh
SKYFLAKE_SKIP_WRAPPER=1 bazelisk mod deps --lockfile_mode=update
```

## Reference

- [`nix_packages` extension][nix_packages]
- [`bazel_wrapper` extension][bazel_wrapper_extension]
- [`bazel_wrapper` macro][bazel_wrapper]

[`example/`] has a module for each extension.

[^1]:
    The store paths are saved in `MODULE.bazel.lock`. Commit
    `MODULE.bazel.lock` to share store paths with other machines.

[^2]:
    Skipping the fetch of the nixpkgs source and the flake evaluation saves
    30-60 s for each flake input on a fresh machine such as a CI runner.

[`example/`]: example
[nix_packages]: docs/extensions/nix_packages.md
[bazel_wrapper_extension]: docs/extensions/bazel_wrapper.md
[bazel_wrapper]: docs/bazel_wrapper.md
[ahead of time]: https://jetify.com/blog/how-we-sped-up-nix-package-installs-in-devbox
[`tools/bazel`]: https://github.com/bazelbuild/bazelisk#ensuring-that-your-developers-use-bazelisk-rather-than-bazel-directly
