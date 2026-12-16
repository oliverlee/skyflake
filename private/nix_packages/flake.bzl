"""The state of a flake in the `nix_packages` extension."""

load("//private/flake:flake_manifest.bzl", "manifest")
load(
    "//private/flake:inline_flake.bzl",
    "inline_flake_files",
    "inline_flake_manifest",
    "package_entry",
)
load(":package.bzl", "synthetic_package_tag")

visibility(["//extensions"])

_INLINE_FLAKE_OUTPUTS_NIX = Label("//private/nix_packages:inline_flake_outputs.nix")

def _flake_state(
        *,
        tag,
        manifest,
        packages,
        generated_files = None,
        enable_bazel_remote_cache = False):
    """Returns the extension's state for a flake.

    The state isn't a tag: it holds the `flake` or `inline_flake` tag, the
    evaluation of the flake, the packages of the flake, and their
    repositories and targets, filled in by the package loop.

    Args:
      tag: The `flake` or `inline_flake` tag.
      manifest: The flake's NAR hash and store paths.
      packages: The `package` tags and stand-in tags of the flake.
      generated_files: `{file-name: content}` generated for an
        `inline_flake` tag, or `None` for a `flake` tag.
      enable_bazel_remote_cache: Whether to declare a repository containing the
        flake's build closure store paths. Only `flake` tags currently support
        this attribute.

    Returns:
      The flake state. Its `repos` and `targets` start empty, and the package
      loop fills them in.
    """
    return struct(
        enable_bazel_remote_cache = enable_bazel_remote_cache,
        manifest = manifest,
        generated_files = generated_files,
        packages = packages,
        repos = {},
        tag = tag,
        targets = {},
    )

def inline_packages_of(tags):
    """Returns stand-in `package` tags for the packages in inline flakes

    Each package name is the last attribute of the entry, e.g. `black` for
    `python3Packages.black`.

    Args:
      tags: The module's `inline_flake` tags.

    Returns:
      Stand-in `package` tags handled like `package` tags declared in the
      module.
    """
    packages = []
    for tag in tags:
        for entry in sorted(tag.packages):
            parsed = package_entry(entry, flake = tag.name, inputs = tag.inputs)
            packages.append(synthetic_package_tag(
                name = parsed.path[-1],
                package = entry,
                binaries = tag.packages[entry],
                flake = tag.name,
            ))
    return packages

def flake_state_from_tag(mctx, *, tag, packages, facts):
    """Returns extension state for a `flake` tag."""
    flake_manifest = manifest(
        mctx,
        flake_file = tag.flake_file,
        facts = facts,
    )
    return _flake_state(
        tag = tag,
        manifest = flake_manifest,
        packages = packages,
        enable_bazel_remote_cache = tag.enable_bazel_remote_cache,
    )

def _package_entries_of_inline_flake(package_tags, tag):
    """Builds the package-entry map for an `inline_flake` tag."""
    entries = {}
    for entry in sorted(tag.packages):
        parsed = package_entry(
            entry,
            flake = tag.name,
            inputs = tag.inputs,
        )
        entries[parsed.path[-1]] = parsed

    for package in package_tags:
        entries[package.name] = package_entry(
            package.package or package.name,
            flake = tag.name,
            inputs = tag.inputs,
        )
    return entries

def inline_flake_state_from_tag(mctx, *, tag, packages, facts):
    """Returns extension state for an `inline_flake` tag."""
    files = inline_flake_files(
        mctx,
        inputs = tag.inputs,
        outputs_nix = _INLINE_FLAKE_OUTPUTS_NIX,
        outputs_args = {
            "packages": _package_entries_of_inline_flake(packages, tag),
            "systems": tag.systems,
        },
    )
    flake_manifest = inline_flake_manifest(
        mctx,
        flake = tag.name,
        inputs = tag.inputs,
        files = files,
        facts = facts,
    )
    return _flake_state(
        tag = tag,
        manifest = flake_manifest,
        packages = packages,
        generated_files = files,
    )
