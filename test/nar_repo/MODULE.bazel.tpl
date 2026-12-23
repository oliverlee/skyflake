bazel_dep(name = "skyflake")
local_path_override(
    module_name = "skyflake",
    path = "..",
)

nix_packages = use_extension("@skyflake//extensions:nix_packages.bzl", "nix_packages")
nix_packages.flake(
    name = "test",
    bazel_remote_cache = "skip_signature_check",
    flake_file = "//:flake/flake.nix",
)
nix_packages.package(
    name = "tool",
    binaries = ["tool"],
    flake = "test",
)

nix_nars = use_extension("@skyflake//private/remote_cache:nix_nars.bzl", "nix_nars")
use_repo(nix_nars, "skyflake_nar_index", {NAR_REPOS})
