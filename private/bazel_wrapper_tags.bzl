"""Tag classes of `bazel_wrapper`, and the record and repository attributes of each."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load(":fetch_paths.bzl", "fetch_paths_of")
load(":flake_dir.bzl", "flake_dir")
load(":flake_tag_attrs.bzl", "COMMON_FLAKE_ATTRS")
load(":inline_flake.bzl", "INLINE_FLAKE_ATTRS", "flake_files", "inline_flake_fetch_paths", "package_entry")

visibility("//...")

# Attributes of both tags. Each is also an attribute of `bazel_wrapper_repo`,
# with the same name.
_SHARED_ATTRS = COMMON_FLAKE_ATTRS | {
    "bash_as_shell_executable": attr.bool(
        doc = "If true, `bin/bash` of the `PATH` is the " +
              "`--shell_executable` of Bazel",
    ),
}

flake_tag = tag_class(
    attrs = _SHARED_ATTRS | {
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
    },
    doc = "Declares the flake of `tools/bazel`. This can only be used " +
          "once by a dev dependency.",
)

inline_flake_tag = tag_class(
    attrs = _SHARED_ATTRS | INLINE_FLAKE_ATTRS | {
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

def _shared_attrs(tag):
    """Returns the attributes of `bazel_wrapper_repo` set by both tags."""
    return {name: getattr(tag, name) for name in _SHARED_ATTRS}

def flake_attrs(mctx, *, tag, facts):
    """Returns the record and the attributes of `bazel_wrapper_repo` for a `flake` tag.

    Args:
      mctx: The module context.
      tag: The `flake` tag.
      facts: Facts recorded by the previous evaluation of the extension.

    Returns:
      `(nar-hash(flake), record, {attribute: value})`
    """
    dir = flake_dir(flake_file = tag.flake_file)
    hash, record = fetch_paths_of(mctx, flake_file = tag.flake_file, facts = facts)

    # A package may be missing for some systems. `bazel_wrapper_repo` fails on
    # those systems only.
    if not [
        packages
        for packages in record["store_paths"].values()
        if "out" in packages.get(tag.package, {})
    ]:
        fail("flake {} has no package {} with an out output".format(
            tag.flake_file,
            tag.package,
        ))

    return hash, record, _shared_attrs(tag) | {
        "record": json.encode(record),
        "flake_dir": paths.join(tag.flake_file.package, dir),
        "ld_library_path": tag.ld_library_path,
        "package": tag.package,
    }

# Name of the inline flake in errors, and its directory in the extension
_FLAKE = "bazel_wrapper"

_OUTPUTS_NIX = Label("//private:bazel_wrapper_inline_flake_outputs.nix")

def inline_flake_attrs(mctx, *, tag, facts):
    """Returns the record and the attributes of `bazel_wrapper_repo` for an `inline_flake` tag.

    Args:
      mctx: The module context.
      tag: The `inline_flake` tag.
      facts: Facts recorded by the previous evaluation of the extension.

    Returns:
      `(nar-hash(flake), record, {attribute: value})`. The record has the
      generated files: `tools/bazel` builds from them when it can't fetch the
      store paths.
    """
    if "nixpkgs" not in tag.inputs:
        fail("the inline flake of bazel_wrapper needs a nixpkgs input for buildEnv")

    files = flake_files(
        mctx,
        inputs = tag.inputs,
        outputs_nix = _OUTPUTS_NIX,
        outputs_args = {
            "libraries": [
                package_entry(entry, flake = _FLAKE, inputs = tag.inputs)
                for entry in tag.libraries
            ],
            "packages": [
                package_entry(entry, flake = _FLAKE, inputs = tag.inputs)
                for entry in tag.packages
            ],
            "systems": tag.systems,
        },
    )
    hash, fetch_paths = inline_flake_fetch_paths(
        mctx,
        flake = _FLAKE,
        inputs = tag.inputs,
        files = files,
        facts = facts,
    )
    record = fetch_paths | {"generated_files": files}
    return hash, record, _shared_attrs(tag) | {
        "record": json.encode(record),
        "inline_flake": True,
        "ld_library_path": bool(tag.libraries),
        "package": "default",
    }
