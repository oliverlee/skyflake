"""
Versions of Bazel and examples for the integration tests.
"""

visibility([
    "//test/...",
    "//tools/update/...",
])

# the versions of Bazel and their flags, starting with the minimum version
#
# `inject_repo` needs Bazel 7.4.0.
#
# `stale_store_paths_error` is the error of `--lockfile_mode=error` after the
# flake of the nix_packages example changes. Bazel 7 records the files of the
# extension instead of facts.
#
# `--experimental_remote_repo_contents_cache` keeps reproducible repos, e.g.
# registry modules, in the remote cache. Bazel 7 doesn't have the flag.
BAZEL_VERSIONS = [
    {
        "flags": [
            "--config=bazel7",
            # `multiple_outputs/` needs `inject_repo`
            "--deleted_packages=multiple_outputs",
            "--lockfile_mode=error",
        ],
        "inject_repo": False,
        "lockfile": "lockfiles/bazel710.MODULE.bazel.lock",
        "stale_store_paths_error": "MODULE.bazel.lock is no longer up-to-date because: One or more files the extension",
        "startup_flags": [],
        "version": "7.1.0",
    },
    {
        "flags": [
            "--config=bazel7",
            "--lockfile_mode=error",
        ],
        "inject_repo": True,
        "lockfile": "lockfiles/bazel740.MODULE.bazel.lock",
        "stale_store_paths_error": "MODULE.bazel.lock is no longer up-to-date because: One or more files the extension",
        "startup_flags": [],
        "version": "7.4.0",
    },
    {
        "flags": [
            "--config=bazel8",
            "--lockfile_mode=error",
        ],
        "inject_repo": True,
        "lockfile": "MODULE.bazel.lock",
        "stale_store_paths_error": "MODULE.bazel.lock is no longer up-to-date because the extension '@@skyflake+//extensions:nix_packages.bzl%nix_packages' has changed its facts",
        "startup_flags": ["--experimental_remote_repo_contents_cache"],
        "version": "pinned",
    },
    {
        "flags": [
            "--config=bazel8",
            "--lockfile_mode=error",
        ],
        "inject_repo": True,
        "lockfile": "lockfiles/bazel8x.MODULE.bazel.lock",
        "stale_store_paths_error": "MODULE.bazel.lock is no longer up-to-date because the extension '@@skyflake+//extensions:nix_packages.bzl%nix_packages' has changed its facts",
        "startup_flags": ["--experimental_remote_repo_contents_cache"],
        "version": "8.x",
    },
    {
        "flags": [
            "--config=bazel9",
            "--lockfile_mode=error",
        ],
        "inject_repo": True,
        "lockfile": "lockfiles/bazel9x.MODULE.bazel.lock",
        "stale_store_paths_error": "MODULE.bazel.lock is no longer up-to-date because the extension '@@skyflake+//extensions:nix_packages.bzl%nix_packages' has changed its facts",
        "startup_flags": ["--experimental_remote_repo_contents_cache"],
        "version": "9.x",
    },
]

# the workspaces of the integration tests, and the versions of Bazel that test
# each one
EXAMPLES = [
    {
        "dir": "example/nix_packages",
        "name": "nix_packages_example",
        "versions": [bazel["version"] for bazel in BAZEL_VERSIONS],
    },
    {
        "dir": "example/bazel_wrapper/binaries",
        "name": "bazel_wrapper_binaries_example",
        "versions": [
            "7.1.0",
            "pinned",
            "9.x",
        ],
    },
    {
        "dir": "example/bazel_wrapper/libraries_and_binaries",
        "name": "bazel_wrapper_libraries_and_binaries_example",
        "versions": [
            "7.1.0",
            "pinned",
            "9.x",
        ],
    },
    {
        "dir": "example/bazel_wrapper/inline_flake",
        "name": "bazel_wrapper_inline_flake_example",
        "versions": [
            "7.1.0",
            "pinned",
            "9.x",
        ],
    },
]
