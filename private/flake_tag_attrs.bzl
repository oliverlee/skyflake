"""Attributes of the tags that declare a flake."""

visibility("//...")

# Attributes of every tag that declares a flake
COMMON_FLAKE_ATTRS = {
    "nix_config": attr.string_dict(
        doc = "Nix settings for fetching and building the packages, " +
              "e.g. `{\"extra-substituters\": \"<url>\"}`",
    ),
}

# Attributes shared by the `flake` and `inline_flake` tags in `nix_packages`
NIX_PACKAGES_FLAKE_ATTRS = COMMON_FLAKE_ATTRS | {
    "name": attr.string(
        mandatory = True,
        doc = "Name of the hub repository. `package` tags in this module " +
              "refer to the flake by this name.",
    ),
    "build_timeout": attr.int(
        default = 30 * 60,
        doc = "Timeout in seconds to build an output from the flake",
    ),
    "fetch_timeout": attr.int(
        default = 10 * 60,
        doc = "Timeout in seconds to fetch an output from a binary cache",
    ),
}
