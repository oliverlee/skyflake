#!/usr/bin/env bash
set -euo pipefail

[[ "$("$HELLO" --version | head -n 1)" == "hello (GNU Hello) 2.12.3" ]]
[[ "$("$CMP" --version | head -n 1)" == "cmp (GNU diffutils) 3.12" ]]
[[ "$("$DIFF" --version | head -n 1)" == "diff (GNU diffutils) 3.12" ]]
