# Architecture

When you open a patch file, the plugin highlights keywords, strings, and comments
using the syntax of each changed file's language, such as Rust or Python.
Background colors show added and removed lines, with a stronger shade for changed
words. The + and - characters stay visible and are included when you copy the
text from the buffer.

The main code is written in Vimscript and works in both Vim and Neovim. It reads
the patch, decides which changes are visible on screen, and applies their colors.
In Neovim, Lua helpers ask Tree-sitter or Vim's syntax engine which parts of the
code are keywords, strings, comments, and other highlighted text. The Vimscript
code uses that information to color the patch.

A hunk is a block beginning with @@ that contains changed lines and nearby
unchanged lines. The plugin works with these blocks when choosing what to show.

## Runtime files

| File | Responsibility |
| --- | --- |
| [plugin/diff_patch_highlight.vim](plugin/diff_patch_highlight.vim) | Registers commands and editor events. The implementation is loaded on demand. |
| [autoload/diff_patch_highlight.vim](autoload/diff_patch_highlight.vim) | Indexes hunks, reconstructs source variants, compares words, selects syntax backends, manages caches, and installs highlights. |
| [lua/diff_patch_highlight/treesitter.lua](lua/diff_patch_highlight/treesitter.lua) | Parses reconstructed source with installed Tree-sitter parsers and converts highlight captures to ranges. |
| [lua/diff_patch_highlight/syntax_ranges.lua](lua/diff_patch_highlight/syntax_ranges.lua) | Collects ordinary Vim syntax ranges in Neovim and resolves overlapping Tree-sitter captures. |

## Highlighting pipeline

```mermaid
flowchart LR
    Buffer[Patch buffer] --> Index[Hunk index]
    Index --> Selected[Visible hunks]
    Selected --> Variants[Before and after text]
    Variants --> Syntax[Syntax ranges]
    Selected --> Words[Changed-word ranges]
    Syntax --> Styles[Combined styles]
    Words --> Styles
    Styles --> Matches[Window highlights]
```

### Editor events and hunk selection

The FileType event enables the buffer and schedules work. Initial painting runs
at BufWinEnter, after file loading has settled. An idle callback also handles
manually setting the filetype in an existing buffer.

The plugin responds to changes in the editor as follows:

| What happens | What the plugin does |
| --- | --- |
| You open or switch to a window showing a patch. | Applies highlights to the hunks visible in that window. |
| You scroll or resize the window. | Highlights newly visible hunks and stops displaying highlights for hunks outside the window. |
| You edit the patch text. | Discards the buffer's cached results and computes highlights again for the visible hunks. |
| You change the colorscheme. | Rebuilds the highlight styles using the new colors. |

The patch index records file headers, languages, and the start and end of each
hunk. Counts in the @@ header tell it how many old and new source lines belong
to the block. File headers and other patch metadata stay outside that code.
Old and new filenames are interpreted separately; settings or an explicit
command can override language detection.

When any part of a hunk is visible, the plugin calculates highlighting for that
whole hunk and remembers the result. For example, if a hunk contains 100 lines
but only its first 10 are on screen, all 100 lines are processed.

Scrolling to another hunk causes its highlighting to be calculated too.
Scrolling back reuses the saved result, unless the patch text or colorscheme
has changed. **:DiffPatchHighlight!** calculates highlighting for every hunk
immediately, including those outside the window.

### Reconstructing source and collecting syntax

For each hunk, the plugin makes two temporary copies of the code:

- The old code contains removed lines and unchanged lines.
- The new code contains added lines and unchanged lines.

For example, this patch changes a value:

```diff
@@ -1,2 +1,2 @@
-let count = 1;
+let count = 2;
 println!("{}", count);
```

The old code passed to the syntax engine is:

```rust
let count = 1;
println!("{}", count);
```

The new code passed to the syntax engine is:

```rust
let count = 2;
println!("{}", count);
```

Only these temporary copies have their leading +, -, or space removed. The
original patch buffer keeps all its characters. The plugin remembers which
patch line each copied line came from so it can apply the colors in the right
place. Unchanged lines use colors from the new code. If the hunk only adds
lines, no removed lines need coloring, so the old copy does not need highlighting.

The two copies are highlighted separately. For example, a comment in removed
code must not make added code look like part of that comment. Each hunk is also
highlighted separately because the patch does not include the code between
hunks.

In Neovim, the plugin uses Tree-sitter when the language parser and highlighting
rules are installed. Tree-sitter identifies the parts of the code that should
have keyword, string, comment, and other syntax colors.

Sometimes rules cover the same text. A string can have one color while an escape
sequence inside it has another. The plugin follows the rules' priorities to
choose a color for each part. If priorities are equal, the later rule wins.
Tree-sitter also reports information that does not set colors, such as whether
text should be spell-checked; the plugin ignores that information.

Otherwise, ordinary language syntax is loaded in a disposable scratch window.
Filetype hooks are suppressed, so formatters and language servers are not started
for that scratch buffer. The collector queries complete Unicode characters and
retains syntax changes. Vim uses the Vimscript collector; Neovim runs this
collector in Lua. Scratch windows are closed and the original layout and view
are restored.

A syntax range is a stretch of a line with the same highlighting, such as a
keyword or part of a comment. Both backends return these ranges with a start
column, exclusive end column, and highlight ID. Columns are zero-based UTF-8
byte offsets because the editor APIs use byte coordinates. There is no
color-array entry per byte;
unhighlighted gaps remain implicit. Mapping a range back to the patch accounts
for its literal marker and the match API's one-based columns.

### Comparing words and combining styles

Removed and added lines are paired in order within each contiguous replacement
block. Tokens retain their original byte positions, including whitespace.
Shared prefixes and suffixes are excluded from the comparison. The remaining
longest-common-subsequence comparison is limited to 10,000 token pairs; larger
comparisons retain only the shared ends. Unpaired lines keep their ordinary diff
background without a guessed word comparison.

For each part of a line, the plugin applies its normal syntax color and style
together with the background for added or removed code. Changed words use a
stronger background. A separate highlight is needed wherever either the syntax
color or the background changes.

For example, in the change from 1 to 2 above, the keyword **let** and the number
**2** keep their usual syntax colors. Only **2** gets the stronger background.

Parts with the same colors and styles reuse the same highlight group. Plain
text keeps its normal color without an extra foreground highlight.

### Installing highlights

Highlights belong to windows. Each window installs matches for its selected
hunks, grouping positions by style and batching at most eight positions per
match. Whole-line backgrounds have lower priority than syntax/word ranges.
Both priorities are below ordinary search highlighting.

Cleanup filters out the plugin's owned match IDs and restores the surviving
matches with their IDs and options. It also restores the previous conceal
setting. The patch buffer and registers are not edited by this process.

## State and invalidation

| Scope | State |
| --- | --- |
| Buffer | Hunk index, prepared hunk results, language override, and enabled state. |
| Window | Selected hunks, installed match IDs, cache generation, and previous conceal setting. |
| Script | Shared highlight styles, colorscheme epoch, and a guard against reentrant updates during scratch-window work. |

Buffer edits invalidate the index and hunk results through changedtick. Explicit
refreshes reset the buffer cache. Colorscheme changes invalidate shared styles
and prepared results. A generation counter ensures windows replace stale matches
even when an explicit refresh leaves the patch text unchanged.

Prepared hunk caches hold final positions grouped by style. Source syntax and
changed-word ranges are intermediate data used while preparing those positions.

## Documentation and development files

| File or directory | Responsibility |
| --- | --- |
| [README.md](README.md) | Installation, commands, keybindings, tests, and benchmark/profiling invocations. |
| [doc/diff-patch-highlight.txt](doc/diff-patch-highlight.txt) | In-editor help for commands, settings, colors, and limitations. |
| [tests/run_tests.sh](tests/run_tests.sh) | Runs integration tests in available Vim/Neovim executables. |
| [tests/test_highlight.vim](tests/test_highlight.vim) | Checks colors, backgrounds, Unicode boundaries, copying, lifecycle events, scrolling, and cache reuse. |
| [tests/fixtures/](tests/fixtures/README.md) | Readable multi-file, whole-module, and added-module patches. The generator recreates them from self-contained source examples. |
| [tests/fixtures/generate.py](tests/fixtures/generate.py) | Generates the checked-in patch examples with standard unified diffs. |
| [tests/benchmark.vim](tests/benchmark.vim) | Measures loading, full-buffer highlighting, cache reuse, refresh, and cleanup in a clean editor. |
| [tests/run_benchmark.sh](tests/run_benchmark.sh) | Chooses the editor/patch and captures benchmark output in a temporary directory. |
| [tests/profile_open.vim](tests/profile_open.vim) | Profiles reopening and redrawing a saved patch in the running editor with its current configuration. |
| [tests/profile_ui.py](tests/profile_ui.py) | Profiles a separate Neovim virtual UI, optionally with real configuration and automatic scrolling checks. Requires pynvim. |
| [.gitignore](.gitignore) | Excludes generated Vim help tags. |

## Scope and limitations

Hunks contain source fragments, so syntax can lack context such as the beginning
of a multiline comment or string. Word pairing is a reading aid rather than a
semantic correspondence between statements. Binary patches and combined merge
diffs retain ordinary diff highlighting.

The initial index visits all patch lines, and selected hunks are prepared in full.
These define the remaining size-dependent work for very large patches. The
benchmark and profiling instructions in the README allow it to be measured
without adding timing results or implementation history to this document.
