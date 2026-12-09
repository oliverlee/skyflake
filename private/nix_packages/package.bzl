"""A stand-in for a `package` tag of the `nix_packages` extension."""

visibility([
    "//extensions",
    "//private/nix_packages",
])

def synthetic_package_tag(*, name, package, binaries, flake):
    """Returns a stand-in for a `package` tag of binaries.

    The struct has every attribute of a `package` tag. The extension handles
    it like a package tag from the module. `package` preserves the original
    entry from the `packages` attribute of an `inline_flake` tag.

    Args:
      name: Name of the package in the hub repository.
      package: Original package entry from an `inline_flake` tag, e.g.
        `python3Packages.black`.
      binaries: Executables in `bin/` of the `out` output.
      flake: Name of the flake.

    Returns:
      package(name = name, package = package, binaries = binaries, flake = flake)
    """
    return struct(
        name = name,
        binaries = binaries,
        build_file_content = "",
        flake = flake,
        outputs = ["out"],
        package = package,
        repo_name = "",
        targets = [],
    )

def package_fetch_paths(manifest, package):
    """Returns a flake's fetch metadata for one package.

    Args:
      manifest: The flake's NAR hash and store paths by system/package.
      package: Package name from the flake's `packages` output.

    Returns:
      The original flake hash and only this package's store paths. Systems
      where the package is unavailable are omitted.
    """
    return {
        "hash": manifest["hash"],
        "store_paths": {
            system: {package: packages[package]}
            for system, packages in manifest["store_paths"].items()
            if package in packages
        },
    }

def package_build_file_content(tag):
    """Returns BUILD file content for a package tag

    Args:
      tag: package tag or tag-like structure.

    Returns:
      Custom BUILD file content if specified, otherwise a BUILD file content
      with a `native_binary` targets for every value in `tag.binary`.
    """
    if tag.build_file_content:
        return tag.build_file_content
    if not tag.binaries:
        fail("package {} sets neither binaries nor build_file_content".format(
            tag.name,
        ))
    if "out" not in tag.outputs:
        fail("package {} sets binaries without the out output".format(
            tag.name,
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
            """.format(binary = binary)
            for binary in tag.binaries
        ],
    )
