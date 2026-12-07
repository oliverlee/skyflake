"""Repository rule that generates `tools/bazel` for a flake."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load(":nix.bzl", "nix_config_options")

visibility("//...")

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
    """Returns the elements of `nix_options` in the script.

    Args:
      nix_config: A dict of Nix settings.

    Returns:
      One line per setting, or an empty string without settings.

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

def _env_bash(rctx, record):
    """Returns `env.bash` for `bazel_wrapper_test`.

    Args:
      rctx: The repository context.
      record: The `bazel_wrapper` record.

    Returns:
      The content of `env.bash`.
    """
    system = _nix_system(rctx)
    packages = record["store_paths"].get(system, {})
    if "out" not in packages.get(rctx.attr.package, {}):
        fail("the bazel_wrapper flake has no package {} with an out output for {}".format(
            rctx.attr.package,
            system,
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
        fail("the root module has no `flake` tag of the `bazel_wrapper` extension")

    record = json.decode(rctx.attr.record)
    rctx.template(
        "bazel",
        Label("//private:bazel_wrapper.bash.tpl"),
        substitutions = {
            "@@BASH_AS_SHELL_EXECUTABLE@@": "true" if rctx.attr.bash_as_shell_executable else "false",
            "@@FLAKE_DIR@@": shell.quote(rctx.attr.flake_dir),
            "@@INLINE_FLAKE@@": "true" if rctx.attr.inline_flake else "false",
            "@@LD_LIBRARY_PATH@@": "true" if rctx.attr.ld_library_path else "false",
            "@@NIX_OPTIONS@@": _nix_options(nix_config = rctx.attr.nix_config),
            "@@PACKAGE@@": shell.quote(rctx.attr.package),
            "@@STORE_PATHS_EXPR@@": shell.quote("\n" + rctx.read(Label("//private:bazel_wrapper_store_paths.nix"))),
        },
        executable = True,
    )
    rctx.file("env.bash", _env_bash(rctx, record), executable = False)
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
        "flake_dir": attr.string(
            doc = "Directory of the flake, relative to the workspace root. " +
                  "Empty for an inline flake.",
        ),
        "inline_flake": attr.bool(
            doc = "If true, `tools/bazel` reads the generated files of the " +
                  "flake in `MODULE.bazel.lock`",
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
        "record": attr.string(
            doc = "JSON of the `bazel_wrapper` record: the NAR hash of the " +
                  "flake, the store paths of its packages for each " +
                  "system, and the generated files of an inline flake. Before " +
                  "Bazel 8.5, `tools/bazel` reads the record from this " +
                  "attribute in `MODULE.bazel.lock`. Bazel 8.5 and later store " +
                  "the record as a fact.",
        ),
    },
    doc = "Generates `tools/bazel` to run Bazel with the packages of a flake",
)
