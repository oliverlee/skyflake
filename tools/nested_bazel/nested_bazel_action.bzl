"""Runs nested Bazel in the workspace archive and exposes the runner's output"""

load("@local_config_bazel//:paths.bzl", "ENV", "OUTPUT_BASE", "WORKSPACE_ROOT")

visibility([
    "//test/...",
    "//tools/...",
])

def _nested_bazel_action_impl(ctx):
    if ctx.attr.output_directory:
        out = ctx.actions.declare_directory(ctx.attr.out)
    else:
        out = ctx.actions.declare_file(ctx.attr.out)
    ctx.actions.run(
        executable = ctx.executable._setup,
        inputs = [ctx.file._archive] + ctx.files.data,
        tools = [
            ctx.attr.bazel_binary[DefaultInfo].files_to_run,
            ctx.executable.runner,
        ],
        outputs = [out],
        # Without 'RUNFILES_DIR', `setup.bash` resolves the paths from the
        # execution root.
        env = ENV | {
            name: ctx.expand_location(value, ctx.attr.data)
            for name, value in ctx.attr.env.items()
        } | {
            "ARCHIVE": ctx.file._archive.path,
            "BAZEL_OUTPUT_BASE": OUTPUT_BASE,
            "BAZEL_WORKSPACE_ROOT": WORKSPACE_ROOT,
            "BIT_BAZEL_BINARY": ctx.executable.bazel_binary.path,
            "NAME": ctx.label.name,
            "OUT": out.path,
            "RUNNER": ctx.executable.runner.path,
        },
        mnemonic = "NestedBazel",
        progress_message = "Running %{label} with a nested Bazel",
        # The nested Bazel runs on the host: it needs the network, the Nix
        # store, and its output base, which persists across runs. The actions
        # of the nested Bazel are still cached in that output base, and in the
        # disk or remote cache that it's configured with.
        execution_requirements = {
            "no-remote-exec": "1",
            "no-sandbox": "1",
            "requires-network": "1",
        },
    )
    return [DefaultInfo(files = depset([out]), runfiles = ctx.runfiles(files = [out]))]

nested_bazel_action = rule(
    implementation = _nested_bazel_action_impl,
    attrs = {
        "bazel_binary": attr.label(
            mandatory = True,
            executable = True,
            cfg = "exec",
            doc = "the nested Bazel, from `bazel_binaries.label`",
        ),
        "data": attr.label_list(
            allow_files = True,
            doc = "files that `runner` reads, relative to '$EXECUTION_ROOT'",
        ),
        "env": attr.string_dict(
            doc = "additional environment variables of `runner`, with " +
                  "`$(execpath)` of `data` expanded",
        ),
        "out": attr.string(
            mandatory = True,
            doc = "the file or directory that `runner` writes to '$OUT'",
        ),
        "output_directory": attr.bool(
            doc = "Declare a directory at `out` for the runner to populate.",
        ),
        "runner": attr.label(
            mandatory = True,
            executable = True,
            cfg = "exec",
            allow_single_file = True,
            doc = "the script that runs the nested Bazel in '$BIT_BAZEL_BINARY'",
        ),
        "_archive": attr.label(
            default = "@git_archive//:archive.tar",
            allow_single_file = True,
        ),
        "_setup": attr.label(
            default = "//tools/nested_bazel:setup",
            executable = True,
            cfg = "exec",
        ),
    },
    doc = "Runs `runner` with a nested Bazel in the archive of the working tree.",
)
