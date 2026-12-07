"""Module extension that generates `tools/bazel` to run Bazel with the packages of a flake.

`--incompatible_strict_action_env` isn't hermetic: it sets the `PATH` of
actions to a hard-coded value, e.g. `/bin:/usr/bin:/usr/local/bin` on macOS.
The tools in those directories, e.g. `/bin/bash`, can differ between machines.
Bazel doesn't track these tools as action inputs: an update to a tool doesn't
invalidate cached action results.

[`tools/bazel`] sets the `PATH` of Bazel to `bin/` of a package of the flake,
e.g. a [`buildEnv`], and writes `.skyflake/bazelrc`. The rc sets the same
`PATH` for actions, tests, and repository rules: `PATH` is the same on every
machine of a system. `PATH` contains the store path of the package: a change
to a tool changes `PATH` and invalidates cached action results. Optionally,
the rc sets the shell executable to the `bash` on that `PATH`.

The extension stores the NAR hash of the flake and the store paths of its
packages in `MODULE.bazel.lock`, as the `bazel_wrapper` record. Like the
repositories of `nix_packages.package`, `tools/bazel` fetches the packages from
the store paths in the record. `tools/bazel` builds them from the flake only
when a fetch fails or the record is stale, e.g. after an edit to the flake and
before Bazel updates `MODULE.bazel.lock`. `tools/bazel` runs on every Bazel
command, but only starts `nix` after a change to the flake directory.

```mermaid
%%{init: {"theme": "neutral", "flowchart": {"defaultRenderer": "elk", "curve": "linear", "padding": 6}, "themeVariables": {"fontFamily": "ui-sans-serif, system-ui, sans-serif", "edgeLabelBackground": "transparent"}}}%%
flowchart TD
    start["tools/bazel"] --> skip["skip?"]
    skip -- yes --> host["Bazel with the host PATH"]
    skip -- no --> changed["changed?"]
    changed -- no --> bazel["Bazel with the PATH of the package"]
    changed -- yes --> tag["tag?"]
    tag -- flake --> matches["record matches?"]
    tag -- inline_flake --> exists["record exists?"]
    matches -- yes --> fetch["fetch?"]
    matches -- no --> build["build"]
    exists -- yes --> fetch
    exists -- no --> fail["fail"]
    fetch -- yes --> rc["write rc"]
    fetch -- no --> build
    build --> rc
    rc --> bazel

    classDef error stroke:#cf222e,color:#cf222e
    class fail error
```

- **skip?**: `SKYFLAKE_SKIP_WRAPPER` is set.
- **changed?**: the flake directory (`MODULE.bazel.lock` for an inline flake)
  changed since the last run.
- **tag?**: the `bazel_wrapper` tag in `MODULE.bazel`.
- **record matches?**: `MODULE.bazel.lock` has a `bazel_wrapper` record with
  the NAR hash of the flake directory.
- **record exists?**: `MODULE.bazel.lock` has a `bazel_wrapper` record. The
  record holds the inline flake, so it matches by construction.
  `--lockfile_mode=error` catches a record that's stale against `MODULE.bazel`.
- **fetch?**: fetch the store path of the package from a binary cache.
- **build**: build the package from the flake.
- **write rc**: write `.skyflake/bazelrc` with the `PATH` of the package, and
  `--lockfile_mode=error` for an inline flake.
- **fail**: print the bootstrap command.

`MODULE.bazel`:

```starlark
bazel_wrapper = use_extension(
    "@skyflake//extensions:bazel_wrapper.bzl",
    "bazel_wrapper",
    dev_dependency = True,
)
bazel_wrapper.flake(
    bash_as_shell_executable = True,
    flake_file = "//tools:nix/bazel-wrapper/flake.nix",
)
```

`packages.<system>` of the flake:

```nix
{
  default = pkgs.buildEnv {
    name = "bazel-env";
    paths = with pkgs; [
      bash
      coreutils
      findutils
      gawk
      gnugrep
      gnused
      nix
    ];
    pathsToLink = [ "/bin" ];
  };
}
```

The [`bazel_wrapper`][bazel_wrapper] macro declares the targets to write and
test `tools/bazel`. [`example/bazel_wrapper`] has modules that use the
extension.

- `bin/` of `package` must include every tool used by Bazel, its actions, and
  its repository rules, e.g. `nix` for the `nix_packages` extension, `sed`,
  `grep`, `awk`, and `find` for the Bazel test runner, or a C++ compiler for
  the autodetected C++ toolchain.
- `tools/bazel` writes `.skyflake/` with a `bazelrc` and symlinks to the
  store paths of the packages. Add `.skyflake/` to `.gitignore`, and to
  `.bazelignore` to keep `//...` from following the symlinks into `/nix/store`.
- With `SKYFLAKE_SKIP_WRAPPER` set, `tools/bazel` doesn't run Bazel with the
  `PATH` from the flake package.
- Use a different flake than the flakes of `nix_packages.flake` to avoid
  unnecessary Nix evaluations.

## Shared libraries

With `ld_library_path = True`, `lib/` of `package` is the `LD_LIBRARY_PATH` of
actions, tests, and repository rules, e.g. for prebuilt binaries that load
shared libraries. The dynamic linker of macOS searches `DYLD_LIBRARY_PATH`
instead.

```starlark
bazel_wrapper.flake(
    bash_as_shell_executable = True,
    flake_file = "//tools:nix/bazel-wrapper/flake.nix",
    ld_library_path = True,
)
```

```nix
{
  default = pkgs.buildEnv {
    name = "bazel-env";
    paths = [
      # Linking only `/bin` of the tools keeps their libraries, e.g. the
      # libraries of `nix`, off the `LD_LIBRARY_PATH`.
      (pkgs.buildEnv {
        name = "bazel-tools";
        paths = with pkgs; [
          bash
          coreutils
          findutils
          gawk
          gnugrep
          gnused
          nix
        ];
        pathsToLink = [ "/bin" ];
      })
    ]
    ++ map pkgs.lib.getLib (
      with pkgs;
      [
        brotli
        zlib
        zstd
      ]
    );
    pathsToLink = [
      "/bin"
      "/lib"
    ];
  };
}
```

## Inline flakes

An `inline_flake` tag declares the flake in `MODULE.bazel` instead of a
`flake.nix`. Its `inputs` and package entries work as in
`nix_packages.inline_flake`. The generated flake builds the nested `buildEnv`
of the previous section with `buildEnv` of the `nixpkgs` input: `bin/` of
`packages` is the `PATH`, and `lib/` of `libraries` is the `LD_LIBRARY_PATH`.

```starlark
bazel_wrapper.inline_flake(
    bash_as_shell_executable = True,
    inputs = {"nixpkgs": "github:NixOS/nixpkgs/<commit>"},
    libraries = ["zlib"],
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

For an inline flake, the record also holds the generated flake, and
`tools/bazel` builds from it. An inline flake has no directory to check:
`tools/bazel` starts `nix` after any change to `MODULE.bazel.lock`.

- A new project needs a bootstrap step. Without a `bazel_wrapper` record in
  `MODULE.bazel.lock`, `tools/bazel` fails. Create the record without the
  Nix `buildEnv`:

  ```sh
  SKYFLAKE_SKIP_WRAPPER=1 bazelisk mod deps --lockfile_mode=update
  ```
- Commit `MODULE.bazel.lock`. Without a committed lockfile, each clone needs
  the bootstrap step.
- `.skyflake/bazelrc` sets `--lockfile_mode=error`. A command fails while
  `MODULE.bazel.lock` is out of date, e.g. after an edit to `MODULE.bazel` or a
  Bazel upgrade. Update it with:

  ```sh
  bazelisk mod deps --lockfile_mode=update
  ```

## Requirements

- `tools/bazel` requires the following on the host `PATH`: `nix` with the
  `nix-command` and `flakes` features, bash 3.2 or later, and `cat`,
  `dirname`, `mkdir`, `readlink`, `rm`, and `sha1sum`, e.g. from coreutils or
  macOS 14.
- Remote execution requires the store paths of the packages on the executors.

[bazel_wrapper]: ../bazel_wrapper.md
[`example/bazel_wrapper`]: ../../example/bazel_wrapper
[`tools/bazel`]: https://github.com/bazelbuild/bazelisk#ensuring-that-your-developers-use-bazelisk-rather-than-bazel-directly
[`buildEnv`]: https://nixos.org/manual/nixpkgs/stable/#sec-building-environment
"""

load("//private:bazel_wrapper_repo.bzl", "bazel_wrapper_repo")
load(
    "//private:bazel_wrapper_tags.bzl",
    "flake_attrs",
    "flake_tag",
    "inline_flake_attrs",
    "inline_flake_tag",
)
load("//private:fetch_paths.bzl", "extension_metadata")

# `@skyflake//:bazel_wrapper.bzl` refers to this repository. The extension
# creates it even without a `flake` or `inline_flake` tag.
_REPO = "skyflake_bazel_wrapper"

def _bazel_wrapper_impl(mctx):
    facts = getattr(mctx, "facts", None)
    recorded = {}

    tags = [
        (tag_attrs, tag)
        for module in mctx.modules
        for tag_attrs, tags in [
            (flake_attrs, module.tags.flake),
            (inline_flake_attrs, module.tags.inline_flake),
        ]
        for tag in tags
    ]
    if len(tags) > 1:
        fail("bazel_wrapper has more than one flake or inline_flake tag")

    attrs = {}
    for tag_attrs, tag in tags:
        # `tools/bazel` is in the workspace of the root module. Bazel ignores
        # the dev dependencies of other modules.
        if not mctx.is_dev_dependency(tag):
            fail("use the bazel_wrapper extension with dev_dependency = True")

        hash, record, attrs = tag_attrs(mctx, tag = tag, facts = facts or {})
        recorded[hash] = record

    bazel_wrapper_repo(name = _REPO, **attrs)

    return extension_metadata(mctx, facts = facts, recorded = recorded)

bazel_wrapper = module_extension(
    implementation = _bazel_wrapper_impl,
    tag_classes = {
        "flake": flake_tag,
        "inline_flake": inline_flake_tag,
    },
    doc = (
        "Generates `tools/bazel` to run Bazel with the `PATH` and the " +
        "shell executable of the packages of a flake. See " +
        "`bazel_wrapper.bzl`."
    ),
)
