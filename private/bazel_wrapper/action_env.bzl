"""Rules that record the shell, `PATH`, and `LD_LIBRARY_PATH` of an action."""

visibility(["//"])

# These are later used by `bazel_wrapper_test` to check that `PATH`, and
# optionally `--shell_executable` and `LD_LIBRARY_PATH`, are set correctly.
def _action_env_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".bash")
    ctx.actions.run_shell(
        outputs = [out],
        command = """\
printf 'action_shell=%q\\naction_path=%q\\naction_library_path=%q\\n' "$BASH" "$PATH" "${LD_LIBRARY_PATH-}" > "$1"
        """,
        arguments = [out.path],
        use_default_shell_env = True,
        mnemonic = "ActionEnv",
    )
    return [DefaultInfo(files = depset([out]))]

action_env = rule(
    implementation = _action_env_impl,
    doc = "Records the shell, `PATH`, and `LD_LIBRARY_PATH` of an action " +
          "in a bash file",
)

def _exec_files_impl(ctx):
    return [DefaultInfo(files = ctx.attr.src[DefaultInfo].files)]

exec_files = rule(
    implementation = _exec_files_impl,
    attrs = {
        "src": attr.label(
            cfg = "exec",
            mandatory = True,
        ),
    },
    doc = "Forwards the files of a target in the exec configuration",
)
