#!/usr/bin/env bash

set -euo pipefail

plugin_root=$(cd -- "$(dirname -- "$0")/.." && pwd)
if (( $# == 0 )); then
    set -- vim nvim
fi
ran=0
for editor in "$@"; do
    if ! command -v "$editor" >/dev/null 2>&1; then
        continue
    fi
    ran=1
    log=$(mktemp /tmp/diff-patch-highlight-test.XXXXXX)
    if NVIM_LOG_FILE="$log.nvim" PATCH_HIGHLIGHT_TEST_ERRORS="$log.errors" \
        "$editor" -N -u NONE -i NONE -n -es -V1"$log" \
        -S "$plugin_root/tests/test_highlight.vim" >"$log.output" 2>&1; then
        echo "$editor: passed"
    else
        if [[ -f "$log.errors" ]]; then
            cat "$log.errors" >&2
        else
            cat "$log.output" "$log" >&2
        fi
        exit 1
    fi
done
if (( ran == 0 )); then
    echo 'No Vim or Neovim executable found.' >&2
    exit 1
fi
