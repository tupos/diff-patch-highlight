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

The FileType event enables diff, Git, and Fugitive status buffers and schedules
work. Initial painting runs at BufWinEnter, after file loading has settled. An
idle callback also handles manually setting the filetype in an existing buffer.

Fugitive uses the git filetype for commit views and :G log -p output. Its
FugitiveObject, FugitivePager, and FugitiveIndex events schedule an idle refresh
after loading or reloading a view. Waiting until file loading settles avoids
calculating the same highlights twice. The plugin colors unified hunks while
keeping Git metadata, Fugitive's filetype, and its navigation mappings. Git
output with no hunks keeps its normal display and conceal setting.

Git histories can contain millions of lines. For these buffers, native editor
searches find hunk headers near the window. Those candidates are read and parsed;
only hunks touching the window receive highlights. Results are cached by patch
line number, so visiting another part of the history does not change earlier
cache entries.
File headers are read separately and reused between nearby hunks. Recorded
patch line numbers account for where each small excerpt appears in the buffer.
The full-buffer command explicitly prepares every hunk.

Fugitive's status view inserts expanded hunks below file entries without Git
file headers. The plugin reads each file's exact old and new paths from
b:fugitive_status.files, separately for the staged and unstaged sections. It
constructs temporary --- and +++ headers for the existing parser. Only those
copies contain the extra headers; the status buffer keeps its original text.
Section locations and nearby file information are reused within a buffer version.
Expanding, collapsing, staging, or unstaging changes the buffer and refreshes its
cached results. Visible status hunks use the same source coloring and rendering
as commit diffs.

The plugin responds to changes in the editor as follows:

| What happens | What the plugin does |
| --- | --- |
| You open or switch to a window showing a patch. | Applies highlights to the hunks visible in that window. |
| You scroll or resize the window. | Highlights newly visible hunks and stops displaying highlights for hunks outside the window. |
| You edit the patch text. | Discards the buffer's cached results and computes highlights again for the visible hunks. |
| You change the colorscheme. | Rebuilds the highlight styles using the new colors. |

For ordinary diff buffers, the patch index records file headers, languages,
and the start and end of each hunk. Counts in the @@ header tell it how many
old and new source lines belong to the block. File headers and other patch
metadata stay outside that code.
Old and new filenames are interpreted separately; settings or an explicit
command can override language detection.

Each hunk also remembers its old and new filenames. **:DiffPatchHighlightFile**
looks up the hunk containing the cursor and displays its filename, or both names
for a rename. It reuses the index when it matches the current patch text.
Otherwise it reads the patch again without calculating or installing colors.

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

You can show the same patch in two splits, with one at the beginning and the
other near the end. The splits share the patch text and remembered highlighting
results, but each displays colors for the hunks visible in its own window.

The plugin uses Vim's **matchaddpos()** function to apply colors. A match is an
instruction to use one highlight style at specified places in a window. Each
place identifies a line and, for part of a line, its columns. Places needing
the same style are sent together, in groups of up to eight per match.

The colors are layered so they do not cover one another incorrectly:

1. Added and removed lines have their background color.
2. Code keeps its syntax colors, and changed words get their stronger background.
3. Search results are highlighted above both, so a searched word remains visible.

The plugin remembers which match instructions it added to each window. When you
scroll to different hunks or disable the plugin, it removes those instructions
and leaves other plugins' highlighting instructions unchanged.

Vim's **conceallevel** option can hide characters in displayed text. The plugin
sets it to zero while showing the patch, so + and - stay visible. When you disable
highlighting or leave the patch buffer, it restores the previous setting. These
operations change the display, not the patch text or the copy/paste registers.

## Remembering results between updates

The plugin keeps different information with the file, with each window, and
across the plugin as a whole:

| Where information is kept | What is remembered |
| --- | --- |
| With the patch buffer | Where the hunks begin and end, their computed highlighting, any manually selected language, and whether the plugin is enabled. Every split showing this buffer can reuse these results. |
| With each window | Which hunks it shows, which highlight instructions the plugin added there, and the previous conceallevel setting. |
| Shared by the plugin | Color and text-style definitions that can be reused across files, and a flag indicating that an update is already running. |

Editing the patch makes its remembered hunk locations and colors out of date,
so they are calculated again. The refresh command also discards those results.
Changing the colorscheme rebuilds the style definitions and the visible hunks'
highlighting using the new colors.

Computed results have a version number. Each window remembers which version it
is displaying. When a refresh produces a new version, the window replaces its
old highlighting even if the patch text itself has not changed.

Creating a temporary code window can trigger more window events. The update
flag prevents those events from starting another update while the first one is
still running.

The saved hunk result is a list of places to highlight, grouped by their style.
Temporary syntax and changed-word ranges are used to build that list.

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
| [tests/benchmark_git.vim](tests/benchmark_git.vim) | Measures visible-hunk preparation, cached updates, and scrolling in a saved Git history. |
| [tests/run_benchmark.sh](tests/run_benchmark.sh) | Chooses the editor, input, and full-buffer or Git benchmark and captures output in a temporary directory. |
| [tests/profile_open.vim](tests/profile_open.vim) | Profiles reopening and redrawing a saved patch in the running editor with its current configuration. |
| [tests/profile_ui.py](tests/profile_ui.py) | Profiles a separate Neovim virtual UI, optionally with real configuration and automatic scrolling checks. Requires pynvim. |
| [.gitignore](.gitignore) | Excludes generated Vim help tags. |

## Scope and limitations

Hunks contain source fragments, so syntax can lack context such as the beginning
of a multiline comment or string. Word pairing is a reading aid rather than a
semantic correspondence between statements. Binary patches and combined merge
diffs retain ordinary diff highlighting.

For ordinary diff buffers, the plugin first reads the whole patch to find file
headers and @@ blocks, so a longer patch makes that first step take more work.
Git views discover hunks near the window instead. In both cases, a visible hunk
is processed as a whole; a hunk containing thousands of lines can take more work
even when only a few of its lines are on screen.

The README contains benchmark and profiling commands for measuring that work
with your own patches and editor configuration.
