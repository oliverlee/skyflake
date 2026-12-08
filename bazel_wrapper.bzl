"""Macro that keeps `tools/bazel` up to date.

`tools/BUILD.bazel`:

```starlark
load("@skyflake//:bazel_wrapper.bzl", "bazel_wrapper")

bazel_wrapper(name = "bazel_wrapper")
```

`.bazelrc`:

```
import %workspace%/.skyflake/bazelrc
```

Run `bazelisk run //tools:bazel_wrapper.update` before adding the `import`.
Bazel fails if `.skyflake/bazelrc` doesn't exist.
"""

load("@rules_shell//shell:sh_binary.bzl", "sh_binary")
load("@rules_shell//shell:sh_test.bzl", "sh_test")
load("//private/bazel_wrapper:action_env.bzl", "action_env", "exec_files")

_GENERATED = Label("@skyflake_bazel_wrapper//:bazel")
_ENV_BASH = Label("@skyflake_bazel_wrapper//:env.bash")

def bazel_wrapper(*, name = "bazel_wrapper", **kwargs):
    """Declares targets that update and check `tools/bazel`.

    `tools/bazel` runs Bazel with the packages of the `flake` tag of the
    `bazel_wrapper` extension in the root module. Bazelisk runs `tools/bazel`.
    The macro must be in `tools/BUILD.bazel`.

    Declares two targets:

    - `<name>.update`: `bazelisk run //tools:<name>.update` writes
      `tools/bazel`.
    - `<name>.test`: fails if `tools/bazel` differs from the generated script,
      or if Bazel doesn't use the options in `.skyflake/bazelrc`.

    Args:
      name: Prefix of the names of the targets.
      **kwargs: Common attributes of `<name>.update` and `<name>.test`, e.g.
        `tags`.
    """
    if native.package_name() != "tools":
        fail("`bazel_wrapper` must be in the `tools` package: bazelisk runs `tools/bazel`")

    sh_binary(
        name = name + ".update",
        srcs = [Label("//private/bazel_wrapper:update_file.bash")],
        args = [
            "$(rootpath {})".format(_GENERATED),
            "tools/bazel",
            "executable",
        ],
        data = [_GENERATED],
        **kwargs
    )

    action_env(
        name = name + ".action_env",
        tags = ["manual"],
        visibility = ["//visibility:private"],
    )

    exec_files(
        name = name + ".exec_action_env",
        src = name + ".action_env",
        tags = ["manual"],
        visibility = ["//visibility:private"],
    )

    sh_test(
        name = name + ".test",
        srcs = [Label("//private/bazel_wrapper:bazel_wrapper_test.bash")],
        data = [
            "bazel",
            name + ".exec_action_env",
            _ENV_BASH,
            _GENERATED,
        ],
        env = {
            "ENV_BASH": "$(rootpath {})".format(_ENV_BASH),
            "EXEC_ACTION_ENV": "$(rootpath {}.exec_action_env)".format(name),
            "GENERATED": "$(rootpath {})".format(_GENERATED),
            "WRAPPER": "$(rootpath bazel)",
        },
        **kwargs
    )
