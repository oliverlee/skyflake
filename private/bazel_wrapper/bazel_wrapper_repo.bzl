"""Repository rule that generates `tools/bazel` for a flake."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")
load("//private/flake:nix_command.bzl", "nix_config_options")

visibility(["//extensions"])

# mappings to a Nix `system`
_NIX_ARCHES = {
    "aarch64": "aarch64",
    "amd64": "x86_64",
    "arm64": "aarch64",
    "x86_64": "x86_64",
}
_NIX_OSES = {
    "linux": "linux",
    "mac os x": "darwin",
}

def _nix_system(rctx):
    return "{}-{}".format(
        _NIX_ARCHES.get(rctx.os.arch, rctx.os.arch),
        _NIX_OSES.get(rctx.os.name, rctx.os.name),
    )

def _nix_options(*, nix_config):
    """Formats Nix settings as Bash array elements.

    Args:
      nix_config: A dict of Nix settings.

    Returns:
      A shell-quoted option list, with one line per setting. Empty when
      `nix_config` is empty.

      For example:

          '--option' 'extra-substituters' 'https://oliverlee.cachix.org'
    """
    lines = [
        "  " + " ".join([
            shell.quote(arg)
            for arg in nix_config_options({name: value})
        ])
        for name, value in sorted(nix_config.items())
    ]
    if not lines:
        return ""
    return "\n" + "\n".join(lines) + "\n"

def _env_bash(rctx, snapshot):
    """Builds the expected environment values checked by `bazel_wrapper_test`.

    Args:
      rctx: The repository context, used to select the host system and read
        its original `PATH` and `LD_LIBRARY_PATH`.
      snapshot: The `bazel_wrapper` snapshot, including store paths by system.

    Returns:
      Shell assignments for the package's `bin/`, optional `bin/bash` and
      `lib/`, and the original repository-rule environment. Fails if the
      package has no `out` output for the host system.
    """
    system = _nix_system(rctx)
    packages = snapshot["store_paths"].get(system, {})
    if "out" not in packages.get(rctx.attr.package, {}):
        fail("the 'bazel_wrapper' flake has no package '{package}' with an 'out' output for '{system}'".format(
            package = rctx.attr.package,
            system = system,
        ))

    expected_path = packages[rctx.attr.package]["out"] + "/bin"

    expected_shell = ""
    if rctx.attr.bash_as_shell_executable:
        expected_shell = packages[rctx.attr.package]["out"] + "/bin/bash"

    expected_library_path = ""
    if rctx.attr.ld_library_path:
        expected_library_path = packages[rctx.attr.package]["out"] + "/lib"

    return """\
expected_path={expected_path}
expected_shell={expected_shell}
expected_library_path={expected_library_path}
repo_env_path={repo_env_path}
repo_env_library_path={repo_env_library_path}
""".format(
        expected_path = shell.quote(expected_path),
        expected_shell = shell.quote(expected_shell),
        expected_library_path = shell.quote(expected_library_path),
        repo_env_path = shell.quote(rctx.getenv("PATH") or ""),
        repo_env_library_path = shell.quote(rctx.getenv("LD_LIBRARY_PATH") or ""),
    )

def _bazel_wrapper_repo_impl(rctx):
    if not rctx.attr.package:
        fail(
            "the 'bazel_wrapper' repository was requested, but no 'flake' or " +
            "'inline_flake' tag was declared",
        )

    snapshot = json.decode(rctx.attr.snapshot)

    flake_file = ""
    if rctx.attr.flake_file:
        flake_file = paths.join(
            rctx.attr.flake_file.package,
            rctx.attr.flake_file.name,
        )

    rctx.template(
        "bazel",
        Label("//private/bazel_wrapper:bazel_wrapper.bash.tpl"),
        substitutions = {
            "@@BASH_AS_SHELL_EXECUTABLE@@": str(rctx.attr.bash_as_shell_executable).lower(),
            "@@FLAKE_FILE@@": shell.quote(flake_file),
            "@@LD_LIBRARY_PATH@@": str(rctx.attr.ld_library_path).lower(),
            "@@NIX_OPTIONS@@": _nix_options(nix_config = rctx.attr.nix_config),
            "@@PACKAGE@@": shell.quote(rctx.attr.package),
            "@@STORE_PATHS_EXPR@@": shell.quote(
                "\n" + rctx.read(
                    Label("//private/bazel_wrapper:bazel_wrapper_store_paths.nix"),
                ),
            ),
        },
        executable = True,
    )
    rctx.file("env.bash", _env_bash(rctx, snapshot), executable = False)
    rctx.file(
        "BUILD.bazel",
        """\
exports_files(
    [
        "bazel",
        "env.bash",
    ],
    visibility = ["//visibility:public"],
)
        """,
        executable = False,
    )

bazel_wrapper_repo = repository_rule(
    implementation = _bazel_wrapper_repo_impl,
    attrs = {
        "bash_as_shell_executable": attr.bool(
            doc = "`bin/bash` of `package` is the shell executable",
        ),
        "flake_file": attr.label(
            doc = "The `flake.nix` label. Omit for an inline flake, whose " +
                  "generated file is read from the lockfile.",
        ),
        "ld_library_path": attr.bool(
            doc = "`lib/` of `package` is the `LD_LIBRARY_PATH`",
        ),
        "nix_config": attr.string_dict(
            doc = "Nix settings for `nix build`",
        ),
        "package": attr.string(
            doc = "`bin/` of this package of the flake is the `PATH`. If " +
                  "empty, the repository fails to fetch.",
        ),
        "snapshot": attr.string(
            doc = "JSON of the `bazel_wrapper` snapshot: the NAR hash of the " +
                  "flake, the store paths of its packages for each " +
                  "system, and the generated files of an inline flake. Before " +
                  "Bazel 8.5, `tools/bazel` reads the snapshot from this " +
                  "attribute in `MODULE.bazel.lock`. Bazel 8.5 and later store " +
                  "the snapshot as a fact.",
        ),
    },
    doc = "Generates `tools/bazel` to run Bazel with the packages of a flake",
)
