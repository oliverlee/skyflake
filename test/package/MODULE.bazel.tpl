bazel_dep(name = "skyflake")
local_path_override(
    module_name = "skyflake",
    path = "..",
)

nix_packages = use_extension("@skyflake//extensions:nix_packages.bzl", "nix_packages")
nix_packages.flake(
    name = "test",
    flake_file = "//:flake/flake.nix",
    nix_config = {
        "extra-substituters": "{BINARY_CACHE}",
        "extra-trusted-public-keys": "{PUBLIC_KEY}",
    },
)
nix_packages.package(
    name = "package",
    build_file_content = 'exports_files(["{FILE}"])',
    flake = "test",
    outputs = ["{OUTPUT}"],
    package = "{PACKAGE}",
    targets = ["{FILE}"],
)
use_repo(nix_packages, "test")
