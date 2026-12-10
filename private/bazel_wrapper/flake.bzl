"""Builds flake manifests and wrapper snapshots for `bazel_wrapper` tags."""

load("//private/flake:flake_manifest.bzl", "manifest")
load(
    "//private/flake:inline_flake.bzl",
    "inline_flake_files",
    "inline_flake_manifest",
    "package_entry",
)

visibility(["//extensions"])

def flake_attrs(mctx, *, tag, facts):
    """Returns the wrapper snapshot and attributes for `bazel_wrapper_repo`.

    Args:
      mctx: The module context.
      tag: The `flake` tag.
      facts: Previous snapshots, keyed by the flake's NAR hash.

    Returns:
      `(snapshot, repo_attrs)`. `snapshot` contains the manifest and an empty
      `generated_files` dict. `repo_attrs` is passed to `bazel_wrapper_repo`:
      it contains `bash_as_shell_executable`, `flake_file`, `ld_library_path`,
      `nix_config`, `package`, and the JSON-encoded `snapshot`.
    """
    snapshot = {
        "generated_files": {},
    } | manifest(
        mctx,
        flake_file = tag.flake_file,
        facts = facts,
    )

    return snapshot, {
        "bash_as_shell_executable": tag.bash_as_shell_executable,
        "nix_config": tag.nix_config,
        "snapshot": json.encode(snapshot),
        "flake_file": tag.flake_file,
        "ld_library_path": tag.ld_library_path,
        "package": tag.package,
    }

_INLINE_FLAKE = "bazel_wrapper"

_OUTPUTS_NIX = Label("//private/bazel_wrapper:bazel_wrapper_inline_flake_outputs.nix")

def inline_flake_attrs(mctx, *, tag, facts):
    """Returns the wrapper snapshot and attributes for `bazel_wrapper_repo`.

    Args:
      mctx: The module context.
      tag: The `inline_flake` tag.
      facts: Previous snapshots, keyed by the flake's NAR hash.

    Returns:
      `(snapshot, repo_attrs)`. `snapshot` contains the manifest and generated
      flake files. `repo_attrs` is passed to `bazel_wrapper_repo`: it contains
      `bash_as_shell_executable`, `ld_library_path`, `nix_config`, `package`,
      and the JSON-encoded `snapshot`. It omits `flake_file`; its absence tells
      the repository rule that this is an inline flake.
    """
    if "nixpkgs" not in tag.inputs:
        fail("the inline flake of 'bazel_wrapper' needs a 'nixpkgs' input for 'buildEnv'")

    files = inline_flake_files(
        mctx,
        inputs = tag.inputs,
        outputs_nix = _OUTPUTS_NIX,
        outputs_args = {
            "libraries": [
                package_entry(entry, flake = _INLINE_FLAKE, inputs = tag.inputs)
                for entry in tag.libraries
            ],
            "packages": [
                package_entry(entry, flake = _INLINE_FLAKE, inputs = tag.inputs)
                for entry in tag.packages
            ],
            "systems": tag.systems,
        },
    )

    snapshot = {
        "generated_files": files,
    } | inline_flake_manifest(
        mctx,
        flake = _INLINE_FLAKE,
        inputs = tag.inputs,
        files = files,
        facts = facts,
    )

    return snapshot, {
        "bash_as_shell_executable": tag.bash_as_shell_executable,
        "nix_config": tag.nix_config,
        "snapshot": json.encode(snapshot),
        "ld_library_path": bool(tag.libraries),
        "package": "default",
    }
