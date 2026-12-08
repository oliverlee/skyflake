# skyflake

A Bazel module that evaluates a Nix flake [ahead of time], allowing later
builds to fetch packages from a binary cache without evaluating the flake.[^1]
The store paths are saved in `MODULE.bazel.lock`: commit it to skip the
evaluation on other machines. A package is built from the flake only when its
store path is stale or can't be fetched.

```starlark
bazel_dep(name = "skyflake", version = "...")
```

## `nix_packages`

Provides the packages of a flake as repositories.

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

Without a `flake.nix`, an `inline_flake` tag declares the inputs and packages
of a flake in `MODULE.bazel`. Each input pins a commit.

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

Generates a [`tools/bazel`] script to run Bazel, its actions, and its
repository rules with a hermetic `PATH` from a flake package.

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

```sh
bazelisk run //tools:bazel_wrapper.update
echo 'import %workspace%/.skyflake/bazelrc' >> .bazelrc
echo '/.skyflake' >> .gitignore
echo '.skyflake' >> .bazelignore
```

Without a `flake.nix`, an `inline_flake` tag lists the tools in `MODULE.bazel`.
Each input pins a commit, and the `nixpkgs` input provides `buildEnv`.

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

`tools/bazel` reads the tools from `MODULE.bazel.lock`. Bootstrap a new project
by creating the snapshot without the Nix `buildEnv`:

```sh
SKYFLAKE_SKIP_WRAPPER=1 bazelisk mod deps --lockfile_mode=update
```

## Reference

- [`nix_packages` extension][nix_packages]
- [`bazel_wrapper` extension][bazel_wrapper_extension]
- [`bazel_wrapper` macro][bazel_wrapper]

[`example/`] has a module for each extension.

[^1]:
    Skipping the fetch of the nixpkgs source and the flake evaluation saves
    30-60 s for each flake input on a fresh machine such as a CI runner.

[`example/`]: example
[nix_packages]: docs/extensions/nix_packages.md
[bazel_wrapper_extension]: docs/extensions/bazel_wrapper.md
[bazel_wrapper]: docs/bazel_wrapper.md
[ahead of time]: https://jetify.com/blog/how-we-sped-up-nix-package-installs-in-devbox
[`tools/bazel`]: https://github.com/bazelbuild/bazelisk#ensuring-that-your-developers-use-bazelisk-rather-than-bazel-directly
