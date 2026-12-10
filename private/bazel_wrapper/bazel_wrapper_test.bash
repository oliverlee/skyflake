#!/usr/bin/env bash
#
# Fails if tools/bazel is stale, or if Bazel doesn't use the options in
# '.skyflake/bazelrc'. The checks use bash builtins as the 'PATH' may not
# include `diff`.

set -euo pipefail

status=0
rc_failed=

# Checks that the actual value $2 matches the expected value $3. On failure,
# reports the check described by $1.
function check
{
  if [[ "$2" != "$3" ]]; then
    printf '%s %q, not %q.\n' "$1" "$2" "$3" >&2
    rc_failed=1
  fi
}

if [[ ! -x "$WRAPPER" || "$(< "$GENERATED")" != "$(< "$WRAPPER")" ]]; then
  printf "'%s' is stale. Run:\n\n  bazelisk run %s.update\n\n" "$WRAPPER" "${TEST_TARGET%.test}" >&2
  status=1
fi

# shellcheck source=/dev/null
source "$ENV_BASH"
# shellcheck source=/dev/null
source "$EXEC_ACTION_ENV"

# `test-setup.sh` of Bazel prepends the runfiles directory, `.`, to `PATH`.
check "--action_env sets the PATH of the test to" "${PATH#.:}" "$expected_path"
check "--host_action_env sets the PATH of actions in the exec configuration to" "$action_path" "$expected_path"
check "--repo_env sets the PATH of repository rules to" "$repo_env_path" "$expected_path"
if [[ -n "$expected_library_path" ]]; then
  check "--action_env sets the LD_LIBRARY_PATH of the test to" "${LD_LIBRARY_PATH-}" "$expected_library_path"
  check "--host_action_env sets the LD_LIBRARY_PATH of actions in the exec configuration to" "$action_library_path" "$expected_library_path"
  check "--repo_env sets the LD_LIBRARY_PATH of repository rules to" "$repo_env_library_path" "$expected_library_path"
fi
if [[ -n "$expected_shell" ]]; then
  check "--shell_executable sets the shell of actions to" "$action_shell" "$expected_shell"
fi

if [[ -n "$rc_failed" ]]; then
  printf 'Run Bazel with bazelisk, add the following to .bazelrc, and ensure it is not overridden:' >&2
  printf '\n\n  import %%workspace%%/.skyflake/bazelrc\n\n' >&2
  status=1
fi

exit "$status"
