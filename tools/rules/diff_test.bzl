"""Test rule that compares two files with `diff` from Nix"""

load("@bazel_skylib//lib:shell.bzl", "shell")

visibility([
    "//docs/...",
    "//test/...",
    "//tools/...",
])

_SCRIPT = """\
#!/usr/bin/env bash

set -euo pipefail

if {diff} --color=always -u {file1} {file2}; then
  exit 0
fi

message={failure_message}
if [[ -n "$message" ]]; then
  printf '\\n%s\\n' "$message" >&2
fi
exit 1
"""

def _diff_test_impl(ctx):
    script = ctx.actions.declare_file(ctx.label.name + ".bash")
    ctx.actions.write(
        script,
        _SCRIPT.format(
            diff = shell.quote(ctx.executable._diff.short_path),
            failure_message = shell.quote(ctx.attr.failure_message),
            file1 = shell.quote(ctx.file.file1.short_path),
            file2 = shell.quote(ctx.file.file2.short_path),
        ),
        is_executable = True,
    )
    runfiles = ctx.runfiles(files = [ctx.file.file1, ctx.file.file2])
    runfiles = runfiles.merge(ctx.attr._diff[DefaultInfo].default_runfiles)
    return [DefaultInfo(executable = script, runfiles = runfiles)]

diff_test = rule(
    implementation = _diff_test_impl,
    attrs = {
        "failure_message": attr.string(
            doc = "Optional message to print when the files differ, e.g. a " +
                  "command that updates `file2`",
        ),
        "file1": attr.label(
            mandatory = True,
            allow_single_file = True,
            doc = "File to compare, shown with `-` in the diff",
        ),
        "file2": attr.label(
            mandatory = True,
            allow_single_file = True,
            doc = "File to compare, shown with `+` in the diff",
        ),
        "_diff": attr.label(
            default = "@nixpkgs//diffutils:diff",
            executable = True,
            cfg = "target",
        ),
    },
    test = True,
    doc = (
        "Fails if `file1` and `file2` differ, printing their unified diff. " +
        "Uses `diff` from Nix rather than relying on the host's `diff`."
    ),
)
