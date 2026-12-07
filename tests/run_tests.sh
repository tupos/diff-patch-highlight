#!/usr/bin/env bash

set -euo pipefail

plugin_root=$(cd -- "$(dirname -- "$0")/.." && pwd)
if (( $# == 0 )); then
    set -- vim nvim
fi
# Optional end-to-end Fugitive checks use an isolated two-commit history.
if [[ -n "${PATCH_HIGHLIGHT_FUGITIVE_RTP:-}" ]]; then
    if [[ ! -r "$PATCH_HIGHLIGHT_FUGITIVE_RTP/plugin/fugitive.vim" ]]; then
        echo 'PATCH_HIGHLIGHT_FUGITIVE_RTP must point to a Fugitive installation.' >&2
        exit 1
    fi
    fugitive_fixture=$(mktemp -d /tmp/diff-patch-highlight-fugitive.XXXXXX)
    trap 'rm -rf -- "$fugitive_fixture"' EXIT
    export PATCH_HIGHLIGHT_FUGITIVE_REPO="$fugitive_fixture"
    git init -q "$fugitive_fixture"
    cat > "$fugitive_fixture/main.rs" <<'EOF'
fn main() {
    let old = 1;
    println!("{old}");
}
EOF
    git -C "$fugitive_fixture" add -- main.rs
    git -C "$fugitive_fixture" -c user.name='Test Author' -c user.email=test@example.invalid \
        -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qm 'Initial Rust module'
    cat > "$fugitive_fixture/main.rs" <<'EOF'
fn main() {
    let fresh = 2;
    println!("{fresh}");
}
EOF
    git -C "$fugitive_fixture" add -- main.rs
    git -C "$fugitive_fixture" -c user.name='Test Author' -c user.email=test@example.invalid \
        -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qm 'Update Rust value'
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
