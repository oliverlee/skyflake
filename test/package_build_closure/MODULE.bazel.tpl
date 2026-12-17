bazel_dep(name = "skyflake")
local_path_override(
    module_name = "skyflake",
    path = "..",
)

nix_packages = use_extension("@skyflake//extensions:nix_packages.bzl", "nix_packages")
nix_packages.flake(
    name = "test",
    build_timeout = 1234,
    enable_bazel_remote_cache = {ENABLE_BAZEL_REMOTE_CACHE},
    flake_file = "//:flake/flake.nix",
    nix_config = {"max-jobs": "2"},
)
nix_packages.package(
    name = "tool",
    binaries = ["tool"],
    flake = "test",
)
# The tool depends on this library. Enable both closures to check which
# configurations apply to the library and which apply only to the tool.
nix_packages.flake(
    name = "test_library",
    build_timeout = 600,
    enable_bazel_remote_cache = {SHARED},
    flake_file = "//:flake/flake.nix",
    nix_config = {"max-jobs": "4"},
)
nix_packages.package(
    name = "library",
    binaries = ["library"],
    flake = "test_library",
)
use_repo(nix_packages, {REPOS})

nix_nars = use_extension("@skyflake//private/remote_cache:nix_nars.bzl", "nix_nars")
use_repo(nix_nars, "skyflake_nar_index")
