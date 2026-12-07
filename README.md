# diff-patch-highlight

A Vim and Neovim plugin for reading unified patch files. Language syntax
colors are combined with addition/deletion backgrounds and stronger backgrounds
for changed words. The original buffer is never rewritten: literal **+** and **-**
markers remain visible and are preserved when copying.

The plugin detects each file's language from its patch headers. Before and after
versions of each hunk are highlighted separately, so deleted comments or strings
do not change the syntax colors of added code. Neovim uses Tree-sitter when its
language parser and highlight queries are installed, with ordinary Vim syntax as
the fallback. No external tools are required.

## Installation

To install with vim-plug, add this inside your existing plugin block:

    Plug 'tupos/diff-patch-highlight'

Run **:PlugInstall**, then restart the editor.

The plugin works with Vim 8.2+ and Neovim 0.10+. With nvim-treesitter installed,
use **:TSInstall rust** (or another language you read) to enable Tree-sitter.
Until a parser is installed, normal Vim syntax highlighting is used automatically.

## Usage

Use **:DiffPatchHighlight** to enable or refresh highlighting and
**:DiffPatchHighlightDisable** to return to ordinary diff syntax. Highlighting is
enabled automatically for buffers with **filetype=diff**, **filetype=git**, or
**filetype=fugitive**.
This includes Fugitive commit views opened from **:G log** with Enter, and
**:G log -p** output. Commit metadata keeps its normal Git syntax, and Git views
without unified hunks keep their normal display. Visible hunks are prepared first;
scrolling prepares new hunks and reuses those already cached. Git views locate
hunks around the viewport without indexing the entire commit history.

Fugitive's **:G** status view is supported too. Press **=** on a changed file to
expand or collapse its hunks. Visible expanded hunks receive source syntax colors;
file entries keep Fugitive's syntax and staging controls.

Use **:DiffPatchHighlight!** to explicitly prepare the entire buffer. On a large
**:G log -p** history this requests processing of every hunk and can be expensive.

Use **:DiffPatchHighlight rust** to select a language for a patch fragment without
file headers. **:echo b:diff_patch_highlight_backends** reports the backend used
for each language. Full command, setting, color, and limitation documentation is
in **:help diff-patch-highlight**.

Use **:DiffPatchHighlightFile** to show the source filename for the hunk under
your cursor without moving it. Renames show **old/path -> new/path**; additions
use the new filename and deletions the old one. Conventional **a/** and **b/**
prefixes and timestamps are removed; Git quotes and escapes are kept as written.
It also works when highlighting is disabled.

## Keybindings

The plugin does not assign keys automatically. To bind its commands, add these
Normal-mode mappings to your .vimrc after setting your leader key:

    nnoremap <silent> <leader>ph :DiffPatchHighlight<CR>
    nnoremap <silent> <leader>pd :DiffPatchHighlightDisable<CR>
    nnoremap <silent> <leader>pr :DiffPatchHighlight rust<CR>
    nnoremap <silent> <leader>pH :DiffPatchHighlight!<CR>

The mappings enable/refresh highlighting, disable it, force Rust highlighting,
and prepare the full buffer, respectively. Replace the keys or the filetype to
suit your setup. If you have not set **mapleader**, the leader key is a backslash,
so the first mapping is **\ph**.
These mappings work in both Vim and Neovim.

To show the hunk's filename with **<leader>pf**, only in diff, Git, and Fugitive
status buffers:

    augroup diff_patch_highlight_file_key
        autocmd!
        autocmd FileType diff,git,fugitive
                    \ nnoremap <buffer> <silent> <leader>pf :DiffPatchHighlightFile<CR>
    augroup END

## Tests and examples

Run the shell examples from the plugin repository's root directory, which
contains this README. Replace example paths with the paths on your machine.

Run the integration tests in all available editors:

    bash tests/run_tests.sh

Or choose one editor:

    bash tests/run_tests.sh nvim

To include tests using your installed Fugitive plugin:

    PATCH_HIGHLIGHT_FUGITIVE_RTP=/path/to/vim-fugitive \
        bash tests/run_tests.sh

These create a temporary Git repository with two Rust commits and exercise
**:G log** followed by Enter, **:G log -p**, and Fugitive's source navigation.
Status-view checks also cover expansion, collapse, staging, and unstaging.
The temporary repository is removed when the tests finish.

The tests cover mixed languages, source foregrounds combined with diff
backgrounds, changed words, multibyte text, literal marker yanks, split windows,
edits, colorscheme changes, missing parsers, and preservation of the original
buffer and registers. Scrolling tests move the viewport across different files,
verify that their syntax appears, and verify reuse when scrolling back.

The longer examples in **tests/fixtures/** include complete Rust and C modules
and a patch with six files in five languages. Open these patch files directly
for manual review; their README explains the cases covered and how to regenerate
them.

## Benchmarks and profiling

From the same repository root, run a benchmark against the added Rust example,
or select your own patch and editor:

    bash tests/run_benchmark.sh
    bash tests/run_benchmark.sh /path/to/change.patch nvim
    bash tests/run_benchmark.sh /path/to/change.patch vim

The benchmark reports ordinary file loading, first-time full-buffer highlighting,
reuse of the unchanged buffer, forced refresh, and disabling/cleanup, in
milliseconds. With no arguments, it uses the added Rust fixture and chooses
Neovim if available, otherwise Vim. The optional arguments select the patch and
editor, respectively.
It writes a JSON report to a temporary directory. Timings use a clean headless
editor, so they exclude your other plugins and interactive screen redraws.

To measure automatic highlighting of a saved Git history instead of full-buffer
preparation, use the optional third argument **git**:

    bash tests/run_benchmark.sh /path/to/history.git nvim git

This reports file loading, first visible-hunk preparation, cached updates, and
scrolling to the end and back. Hunk counts show how much was actually cached.
The profiling environment variable below also works with this mode.

For a detailed function profile:

    PATCH_HIGHLIGHT_BENCHMARK_PROFILE=/tmp/diff-patch-highlight.profile \
        bash tests/run_benchmark.sh /path/to/change.patch nvim

Use separate, sequential processes for repeated timing samples, with the same
patch and editor settings. Function profiling adds overhead: use it to locate
bottlenecks, and the ordinary benchmark to compare elapsed times. The profile's
tables sorted by total and self time help distinguish expensive functions from
the cost of their callees.

To profile opening and redraw inside your already running editor, view a saved
patch and run:

    :runtime tests/profile_open.vim

It reports open/redraw and cached-update timings, plus the paths to the full
function profile and JSON report. This uses your current configuration and
includes its autocommands. The script refuses unsaved changes and does not write
the patch or your configuration.

An optional virtual-UI reproduction uses Python with pynvim installed:

    python3 tests/profile_ui.py /path/to/change.patch \
        --config /path/to/init.vim --check-scrolling

Omit **--config** for a clean plugin-only reproduction. **--editor** selects the
Neovim executable; **--columns** and **--rows** control the UI dimensions and
default to 160 and 65. For example:

    python3 tests/profile_ui.py /path/to/change.patch \
        --config /path/to/init.vim --columns 160 --rows 65

This starts a separate editor and writes a JSON report and detailed profile to
a temporary directory. The report includes open/redraw timings, the syntax
backends, and a small file-loading event trace.

The scrolling check uses real cursor motions and redraws, without manually
dispatching the scroll event. Use a multi-hunk patch for this check.

## Architecture and limitations

See [ARCHITECTURE.md](ARCHITECTURE.md) for the highlighting pipeline, cache
lifecycle, range representation, and responsibilities of each plugin file.

Patch hunks contain incomplete source code, so syntax highlighting is best effort,
especially when a hunk begins inside a multiline string or comment. Combined merge
diffs and binary patches retain ordinary diff highlighting.

## License

MIT. See [LICENSE](LICENSE) for the full terms.
