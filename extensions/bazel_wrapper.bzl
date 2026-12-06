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
the rc sets the shell executable to the `bash` on that `PATH`. Like the
repositories of `nix_packages.package`, the script fetches the packages from
their store paths and builds them from the flake only when the store paths are
stale or can't be fetched.

`MODULE.bazel`:

```starlark
bazel_wrapper = use_extension(
    "@skyflake//extensions:bazel_wrapper.bzl",
    "bazel_wrapper",
    dev_dependency = True,
)
bazel_wrapper.flake(
    flake_file = "//tools:nix/bazel-wrapper/flake.nix",
    shell_executable = "bash",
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

  # `shell_executable = "bash"`: Bazel runs `bin/bash` of this package.
  inherit (pkgs) bash;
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
- The store paths are recorded in `MODULE.bazel.lock`.
- Use a different flake than the flakes of `nix_packages.flake` to avoid
  unnecessary Nix evaluations.

## Shared libraries

With `ld_library_path = True`, `lib/` of `package` is the `LD_LIBRARY_PATH` of
actions, tests, and repository rules, e.g. for prebuilt binaries that load
shared libraries. The dynamic linker of macOS searches `DYLD_LIBRARY_PATH`
instead.

```starlark
bazel_wrapper.flake(
    flake_file = "//tools:nix/bazel-wrapper/flake.nix",
    ld_library_path = True,
    shell_executable = "bash",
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

  inherit (pkgs) bash;
}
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

load("@bazel_skylib//lib:paths.bzl", "paths")
load("//private:bazel_wrapper_repo.bzl", "bazel_wrapper_repo")
load("//private:fetch_paths.bzl", "extension_metadata", "fetch_paths_of")
load("//private:flake_dir.bzl", "flake_dir")
load("//private:flake_tag_attrs.bzl", "COMMON_FLAKE_ATTRS")

_flake = tag_class(
    attrs = COMMON_FLAKE_ATTRS | {
        "flake_file": attr.label(
            mandatory = True,
            doc = "`flake.nix` of the flake. Every file in its directory " +
                  "is part of the flake.",
        ),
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
        "shell_executable": attr.string(
            doc = "`bin/bash` of this package of the flake is the " +
                  "`--shell_executable` of Bazel. Must provide the " +
                  "`bin/bash` of `package`.",
        ),
    },
    doc = "Declares the flake of `tools/bazel`. This can only be used " +
          "once by a dev dependency.",
)

# `@skyflake//:bazel_wrapper.bzl` refers to this repository. The extension
# creates it even without a `flake` tag. Without facts, `tools/bazel` reads the
# store paths in `MODULE.bazel.lock` from the attributes of this repository.
_REPO = "skyflake_bazel_wrapper"

def _repo_attrs(mctx, *, tag, facts):
    """Returns the attributes of `bazel_wrapper_repo` for a `flake` tag.

    Args:
      mctx: The module context.
      tag: The `flake` tag.
      facts: Facts recorded by the previous evaluation of the extension.

    Returns:
      `(nar-hash(flake), fetch-paths(flake), {attribute: value})`
    """

    # `tools/bazel` is in the workspace of the root module. Bazel ignores the
    # dev dependencies of other modules.
    if not mctx.is_dev_dependency(tag):
        fail("use the bazel_wrapper extension with dev_dependency = True")

    dir = flake_dir(flake_file = tag.flake_file)
    hash, fetch_paths = fetch_paths_of(mctx, flake_file = tag.flake_file, facts = facts)

    # A package may be missing for some systems. `bazel_wrapper_repo` fails on
    # those systems only.
    for package in [tag.package, tag.shell_executable]:
        if package and not [
            packages
            for packages in fetch_paths["store_paths"].values()
            if "out" in packages.get(package, {})
        ]:
            fail("flake {} has no package {} with an out output".format(
                tag.flake_file,
                package,
            ))

    return hash, fetch_paths, {
        "fetch_paths": json.encode(fetch_paths),
        "flake_dir": paths.join(tag.flake_file.package, dir),
        "ld_library_path": tag.ld_library_path,
        "nix_config": tag.nix_config,
        "package": tag.package,
        "shell_package": tag.shell_executable,
    }

def _bazel_wrapper_impl(mctx):
    facts = getattr(mctx, "facts", None)
    recorded = {}

    attrs = None
    for module in mctx.modules:
        for tag in module.tags.flake:
            if attrs:
                fail("bazel_wrapper has more than one flake tag")
            hash, fetch_paths, attrs = _repo_attrs(
                mctx,
                tag = tag,
                facts = facts or {},
            )
            recorded[hash] = fetch_paths

    bazel_wrapper_repo(name = _REPO, **(attrs or {}))

    return extension_metadata(mctx, facts = facts, recorded = recorded)

bazel_wrapper = module_extension(
    implementation = _bazel_wrapper_impl,
    tag_classes = {
        "flake": _flake,
    },
    doc = (
        "Generates `tools/bazel` to run Bazel with the `PATH` and the " +
        "shell executable of the packages of a flake. See " +
        "`bazel_wrapper.bzl`."
    ),
)
