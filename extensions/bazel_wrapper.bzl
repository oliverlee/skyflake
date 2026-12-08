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

The extension stores a snapshot of the flake's NAR hash and package store
paths in `MODULE.bazel.lock`. Like the
repositories of `nix_packages.package`, `tools/bazel` fetches the packages from
the store paths in the snapshot. `tools/bazel` builds them from the flake only
when a fetch fails or the snapshot is stale, e.g. after an edit to the flake and
before Bazel updates `MODULE.bazel.lock`. `tools/bazel` runs on every Bazel
command, but only starts `nix` after a change to the flake directory.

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

For an inline flake, the snapshot also holds the generated flake, and
`tools/bazel` builds from it. An inline flake has no directory to check:
`tools/bazel` starts `nix` after any change to `MODULE.bazel.lock`.

- A new project needs a bootstrap step. Without a `bazel_wrapper` snapshot in
  `MODULE.bazel.lock`, `tools/bazel` fails. Create the snapshot without the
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

load("//private:extension_metadata.bzl", "extension_metadata")
load("//private/bazel_wrapper:bazel_wrapper_repo.bzl", "bazel_wrapper_repo")
load("//private/bazel_wrapper:flake.bzl", "flake_attrs", "inline_flake_attrs")
load(
    "//private/flake:tag_attrs.bzl",
    "FLAKE_ATTRS",
    "INLINE_FLAKE_ATTRS",
)

_SHELL_EXE_ATTR = {
    "bash_as_shell_executable": attr.bool(
        doc = "If true, `bin/bash` of the `PATH` is the " +
              "`--shell_executable` of Bazel",
    ),
}

_flake = tag_class(
    attrs = _SHELL_EXE_ATTR | FLAKE_ATTRS | {
        "ld_library_path": attr.bool(
            doc = "If true, `lib/` of `package` is the `LD_LIBRARY_PATH` " +
                  "of the actions and the repository rules of Bazel, e.g. " +
                  "for prebuilt binaries that load shared libraries",
        ),
        "package": attr.string(
            default = "default",
            doc = "`bin/` of this package of the flake is the `PATH` of " +
                  "Bazel, its actions, and its repository rules, e.g. a " +
                  "`buildEnv` of the tools used by Bazel",
        ),
    },
    doc = "Declares the flake of `tools/bazel`. This can only be used " +
          "once by a dev dependency.",
)

_inline_flake = tag_class(
    attrs = _SHELL_EXE_ATTR | INLINE_FLAKE_ATTRS | {
        "libraries": attr.string_list(
            doc = "Package entries. `lib/` of these packages is the " +
                  "`LD_LIBRARY_PATH` of the actions and the repository " +
                  "rules of Bazel, e.g. for prebuilt binaries that load " +
                  "shared libraries.",
        ),
        "packages": attr.string_list(
            mandatory = True,
            doc = "Package entries, e.g. `bash` or `mytools#formatter`. " +
                  "`bin/` of these packages is the `PATH` for Bazel, its " +
                  "actions, and its repository rules.",
        ),
    },
    doc = "Declares the flake of `tools/bazel` from flake inputs and a " +
          "list of packages. This can only be used once by a dev " +
          "dependency, instead of a `flake` tag.",
)

# `@skyflake//:bazel_wrapper.bzl` refers to this repository. This avoids the
# need for a user to `use_repo`.
_REPO = "skyflake_bazel_wrapper"

def _bazel_wrapper_impl(mctx):
    tags = []
    for module in mctx.modules:
        tags.extend([(flake_attrs, tag) for tag in module.tags.flake])
        tags.extend([(inline_flake_attrs, tag) for tag in module.tags.inline_flake])

    if len(tags) > 1:
        fail("`bazel_wrapper` has more than one `flake` or `inline_flake` tag")

    facts = {}
    attrs = {}

    if tags:
        tag_attrs, tag = tags[0]

        # `tools/bazel` is in the workspace of the root module and Bazel ignores
        # the dev dependencies of other modules.
        if not mctx.is_dev_dependency(tag):
            fail("use the `bazel_wrapper` extension with `dev_dependency = True`")

        snapshot, attrs = tag_attrs(
            mctx,
            tag = tag,
            facts = getattr(mctx, "facts", {}),
        )
        facts[snapshot["hash"]] = snapshot

    bazel_wrapper_repo(name = _REPO, **attrs)

    return extension_metadata(
        mctx,
        facts = facts,
    )

bazel_wrapper = module_extension(
    implementation = _bazel_wrapper_impl,
    tag_classes = {
        "flake": _flake,
        "inline_flake": _inline_flake,
    },
    doc = (
        "Generates `tools/bazel` to run Bazel with the `PATH` and the " +
        "shell executable of the packages of a flake. See " +
        "`bazel_wrapper.bzl`."
    ),
)
