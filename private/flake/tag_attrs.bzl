"""Attributes shared by tags that declare flakes."""

visibility([
    "//extensions",
    "//private/bazel_wrapper",
    "//private/flake",
])

DEFAULT_SYSTEMS = [
    "x86_64-linux",
    "aarch64-linux",
    "aarch64-darwin",
]

COMMON_FLAKE_ATTRS = {
    "nix_config": attr.string_dict(
        doc = 'Nix settings for fetching and building the packages, e.g. `{"extra-substituters": "<url>"}`',
    ),
}

FLAKE_ATTRS = COMMON_FLAKE_ATTRS | {
    "flake_file": attr.label(
        mandatory = True,
        doc = "`flake.nix` of the flake. Every file in its directory " +
              "is part of the flake.",
    ),
}

INLINE_FLAKE_ATTRS = COMMON_FLAKE_ATTRS | {
    "inputs": attr.string_dict(
        mandatory = True,
        doc = "Flake reference of each input, by name. Each reference is " +
              "`inputs.<name>.url` in the generated `flake.nix` and must " +
              "pin a commit, e.g. `github:NixOS/nixpkgs/<commit>`.",
    ),
    "systems": attr.string_list(
        default = DEFAULT_SYSTEMS,
        doc = "Systems to evaluate the packages for",
    ),
}
