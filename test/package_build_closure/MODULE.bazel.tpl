bazel_dep(name = "skyflake")
local_path_override(
    module_name = "skyflake",
    path = "..",
)

nix_packages = use_extension("@skyflake//extensions:nix_packages.bzl", "nix_packages")
nix_packages.flake(
    name = "test",
    enable_bazel_remote_cache = {ENABLE_BAZEL_REMOTE_CACHE},
    flake_file = "//:flake/flake.nix",
)
nix_packages.package(
    name = "tool",
    binaries = ["tool"],
    flake = "test",
)
use_repo(nix_packages, {REPOS})
