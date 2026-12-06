"""
Macro for the integration tests that run Bazel in the archive of the working tree.
"""

load("@local_config_bazel//:paths.bzl", "OUTPUT_BASE", "WORKSPACE_ROOT")
load(
    "@rules_bazel_integration_test//bazel_integration_test:defs.bzl",
    _bazel_integration_test = "bazel_integration_test",
)

visibility(["//test/..."])

def _escape_make_variables(path):
    # 'env' expands Make variables
    return path.replace("$", "$$")

def bazel_integration_test(
        *,
        name,
        bazel_binary,
        runner,
        data = [],
        env = {},
        output_contains = None):
    """
    Runs a script with Bazel in the archive of the working tree.

    `setup.bash` extracts the archive to a directory in the output base of the
    outer Bazel, and runs `runner` in it with the arguments of the test.

    Args:
      name: **str**
        the name of the test
      bazel_binary: **label**
        the inner Bazel, from `bazel_binaries.label`
      runner: **label**
        the script that runs the inner Bazel in `$BIT_BAZEL_BINARY`
      data: **list[label]**
        additional runfiles of `runner`
      env: **dict[str, str]**
        additional environment variables of `runner`
      output_contains: **str**
        if set, the test fails unless this string is in stdout or stderr of
        `runner`
    """
    _bazel_integration_test(
        name = name,
        # The values of these variables differ between machines and are part of
        # the cache key of this test. The actions of the inner Bazel are still
        # shared through the remote cache.
        additional_env_inherit = [
            # tools that the example finds on 'PATH', e.g. 'nix'
            "PATH",
            # the caches of bazelisk and nix, and the config of nix
            "HOME",
            "XDG_CACHE_HOME",
            # the CA certificates for 'nix', which some installers set
            "NIX_SSL_CERT_FILE",
        ],
        bazel_binary = bazel_binary,
        data = data + [
            runner,
            "@git_archive//:archive.tar",
        ],
        env = env | ({"OUTPUT_CONTAINS": output_contains} if output_contains else {}) | {
            "ARCHIVE": "$(rlocationpath @git_archive//:archive.tar)",
            "BAZEL_OUTPUT_BASE": _escape_make_variables(OUTPUT_BASE),
            "BAZEL_WORKSPACE_ROOT": _escape_make_variables(WORKSPACE_ROOT),
            # `bazel run` of a test doesn't set `TEST_TARGET`
            "NAME": name,
            "RUNNER": "$(rlocationpath {})".format(runner),
        },
        tags = [
            "no-sandbox",
            "requires-network",
        ],
        test_runner = "//tools/nested_bazel:setup",
    )
