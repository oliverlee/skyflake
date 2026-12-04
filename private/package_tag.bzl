"""A stand-in for a `package` tag of the `nix_packages` extension."""

visibility("//...")

def make_package_tag(*, name, binaries, flake):
    """Returns a stand-in for a `package` tag of binaries.

    The struct has every attribute of a `package` tag. The extension handles
    it like the `package` tags of the module, e.g. for each key of the
    `packages` attribute of an `inline_flake` tag.

    Args:
      name: Name of the package in the hub repository.
      binaries: Executables in `bin/` of the `out` output.
      flake: Name of the flake.

    Returns:
          package(name = name, binaries = binaries, flake = flake)
    """
    return struct(
        name = name,
        binaries = binaries,
        build_file_content = "",
        flake = flake,
        outputs = ["out"],
        package = "",
        repo_name = "",
        targets = [],
    )
