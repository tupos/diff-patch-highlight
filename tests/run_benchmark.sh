#!/usr/bin/env bash

set -euo pipefail

plugin_root=$(cd -- "$(dirname -- "$0")/.." && pwd)
if (( $# > 3 )); then
    echo 'Usage: run_benchmark.sh [PATCH] [EDITOR] [full|git]' >&2
    exit 1
fi
patch="$plugin_root/tests/fixtures/added-rust-module.patch"
if (( $# >= 1 )); then
    patch="$1"
fi
if (( $# >= 2 )); then
    editor="$2"
elif command -v nvim >/dev/null 2>&1; then
    editor=nvim
else
    editor=vim
fi
if [[ ! -f "$patch" ]]; then
    echo "Patch file not found: $patch" >&2
    exit 1
fi
benchmark_script="$plugin_root/tests/benchmark.vim"
if (( $# == 3 )); then
    case "$3" in
        full) ;;
        git) benchmark_script="$plugin_root/tests/benchmark_git.vim" ;;
        *) echo 'Benchmark mode must be full or git.' >&2; exit 1 ;;
    esac
fi
editor_version=$("$editor" --version)
if [[ "$editor_version" == NVIM* ]]; then
    set -- --headless -u NONE -i NONE -n
else
    set -- -N -u NONE -i NONE -n -es
fi
report_dir=$(mktemp -d /tmp/diff-patch-highlight-benchmark.XXXXXX)
if NVIM_LOG_FILE="$report_dir/nvim.log" \
    PATCH_HIGHLIGHT_BENCHMARK_PATCH="$patch" \
    PATCH_HIGHLIGHT_BENCHMARK_REPORT="$report_dir/report.json" \
    "$editor" "$@" -V1"$report_dir/editor.log" \
    -S "$benchmark_script" >"$report_dir/output" 2>&1; then
    cat "$report_dir/report.json"
    echo "Report: $report_dir/report.json"
else
    cat "$report_dir/output" "$report_dir/editor.log" >&2
    exit 1
fi
