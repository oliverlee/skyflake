<!-- Generated with Stardoc: http://skydoc.bazel.build -->

Module extension that generates `tools/bazel` to run Bazel with the packages of a flake.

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

<a id="bazel_wrapper"></a>

## bazel_wrapper

<pre>
bazel_wrapper = use_extension("@skyflake//extensions:bazel_wrapper.bzl", "bazel_wrapper")
bazel_wrapper.flake(<a href="#bazel_wrapper.flake-bash_as_shell_executable">bash_as_shell_executable</a>, <a href="#bazel_wrapper.flake-flake_file">flake_file</a>, <a href="#bazel_wrapper.flake-ld_library_path">ld_library_path</a>, <a href="#bazel_wrapper.flake-nix_config">nix_config</a>, <a href="#bazel_wrapper.flake-package">package</a>)
bazel_wrapper.inline_flake(<a href="#bazel_wrapper.inline_flake-bash_as_shell_executable">bash_as_shell_executable</a>, <a href="#bazel_wrapper.inline_flake-inputs">inputs</a>, <a href="#bazel_wrapper.inline_flake-libraries">libraries</a>, <a href="#bazel_wrapper.inline_flake-nix_config">nix_config</a>, <a href="#bazel_wrapper.inline_flake-packages">packages</a>,
                           <a href="#bazel_wrapper.inline_flake-systems">systems</a>)
</pre>

Generates `tools/bazel` to run Bazel with the `PATH` and the shell executable of the packages of a flake. See `bazel_wrapper.bzl`.


**TAG CLASSES**

<a id="bazel_wrapper.flake"></a>

### flake

Declares the flake of `tools/bazel`. This can only be used once by a dev dependency.

**Attributes**

| Name  | Description | Type | Mandatory | Default |
| :------------- | :------------- | :------------- | :------------- | :------------- |
| <a id="bazel_wrapper.flake-bash_as_shell_executable"></a>bash_as_shell_executable |  If true, `bin/bash` of the `PATH` is the `--shell_executable` of Bazel   | Boolean | optional |  `False`  |
| <a id="bazel_wrapper.flake-flake_file"></a>flake_file |  `flake.nix` of the flake. Every file in its directory is part of the flake.   | <a href="https://bazel.build/concepts/labels">Label</a> | required |  |
| <a id="bazel_wrapper.flake-ld_library_path"></a>ld_library_path |  If true, `lib/` of `package` is the `LD_LIBRARY_PATH` of the actions and the repository rules of Bazel, e.g. for prebuilt binaries that load shared libraries   | Boolean | optional |  `False`  |
| <a id="bazel_wrapper.flake-nix_config"></a>nix_config |  Nix settings for fetching and building the packages, e.g. `{"extra-substituters": "<url>"}`   | <a href="https://bazel.build/rules/lib/dict">Dictionary: String -> String</a> | optional |  `{}`  |
| <a id="bazel_wrapper.flake-package"></a>package |  `bin/` of this package of the flake is the `PATH` of Bazel, its actions, and its repository rules, e.g. a `buildEnv` of the tools used by Bazel   | String | optional |  `"default"`  |

<a id="bazel_wrapper.inline_flake"></a>

### inline_flake

Declares the flake of `tools/bazel` from flake inputs and a list of packages. This can only be used once by a dev dependency, instead of a `flake` tag.

**Attributes**

| Name  | Description | Type | Mandatory | Default |
| :------------- | :------------- | :------------- | :------------- | :------------- |
| <a id="bazel_wrapper.inline_flake-bash_as_shell_executable"></a>bash_as_shell_executable |  If true, `bin/bash` of the `PATH` is the `--shell_executable` of Bazel   | Boolean | optional |  `False`  |
| <a id="bazel_wrapper.inline_flake-inputs"></a>inputs |  Flake reference of each input, by name. Each reference is `inputs.<name>.url` in the generated `flake.nix` and must pin a commit, e.g. `github:NixOS/nixpkgs/<commit>`.   | <a href="https://bazel.build/rules/lib/dict">Dictionary: String -> String</a> | required |  |
| <a id="bazel_wrapper.inline_flake-libraries"></a>libraries |  Package entries. `lib/` of these packages is the `LD_LIBRARY_PATH` of the actions and the repository rules of Bazel, e.g. for prebuilt binaries that load shared libraries.   | List of strings | optional |  `[]`  |
| <a id="bazel_wrapper.inline_flake-nix_config"></a>nix_config |  Nix settings for fetching and building the packages, e.g. `{"extra-substituters": "<url>"}`   | <a href="https://bazel.build/rules/lib/dict">Dictionary: String -> String</a> | optional |  `{}`  |
| <a id="bazel_wrapper.inline_flake-packages"></a>packages |  Package entries, e.g. `bash` or `mytools#formatter`. `bin/` of these packages is the `PATH` for Bazel, its actions, and its repository rules.   | List of strings | required |  |
| <a id="bazel_wrapper.inline_flake-systems"></a>systems |  Systems to evaluate the packages for   | List of strings | optional |  `["x86_64-linux", "aarch64-linux", "aarch64-darwin"]`  |


