"""Attributes shared by repository rules that consume flakes."""

visibility([
    "//private/bazel_wrapper",
    "//private/nix_packages",
    "//private/remote_cache",
])

COMMON_FLAKE_REPO_ATTRS = {
    "nix_config": attr.string_dict(
        doc = "Nix settings for `nix build`.",
    ),
}

PACKAGE_BUILD_REPO_ATTRS = COMMON_FLAKE_REPO_ATTRS | {
    "build_timeout": attr.int(
        mandatory = True,
        doc = "Timeout in seconds for building a package.",
    ),
}
