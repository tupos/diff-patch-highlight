" Integration tests run with -u NONE in Vim and Neovim. They inspect the actual
" installed matches, so syntax foregrounds and diff backgrounds must coexist.
let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
execute 'set runtimepath^=' . fnameescape(s:root)
syntax on
filetype on
set background=light
if exists('+termguicolors')
    set termguicolors
endif
colorscheme shine
highlight Normal guifg=#111111 guibg=#ffffff ctermfg=0 ctermbg=15
highlight DiffAdd guifg=NONE guibg=#e6ffec ctermbg=194
highlight DiffDelete guifg=NONE guibg=#ffebe9 ctermbg=224
let g:diff_patch_highlight_treesitter = 0
runtime plugin/diff_patch_highlight.vim

" Select the highest-priority positional match covering a byte in the patch.
function! s:GroupAt(line, col) abort
    let found = ''
    let priority = -1000
    for item in getmatches()
        if !has_key(item, 'pos1')
            continue
        endif
        for key in filter(keys(item), 'v:val =~# "^pos"')
            let position = item[key]
            if position[0] == a:line && (len(position) == 1
                        \ || (a:col >= position[1] && a:col < position[1] + position[2]))
                        \ && item.priority >= priority
                let found = item.group
                let priority = item.priority
            endif
        endfor
    endfor
    return found
endfunction

function! s:ColorAt(line, col, color) abort
    return synIDattr(synIDtrans(hlID(s:GroupAt(a:line, a:col))), a:color, 'gui')
endfunction

function! s:Open(lines) abort
    enew!
    call setline(1, a:lines)
    setlocal nomodified conceallevel=2
    let tick = b:changedtick
    let registers = [getreg('"'), getreg('0')]
    let buffers = len(getbufinfo())
    setfiletype diff
    " Match the real file-open lifecycle: FileType prepares, BufWinEnter paints.
    doautocmd BufWinEnter
    DiffPatchHighlight!
    call assert_equal(a:lines, getline(1, '$'), 'Patch bytes changed')
    call assert_equal(tick, b:changedtick, 'Highlighter changed the buffer')
    call assert_false(&modified, 'Highlighter set modified')
    call assert_equal(registers, [getreg('"'), getreg('0')], 'Registers changed')
    call assert_equal(buffers, len(getbufinfo()), 'Scratch buffer leaked')
    call assert_equal(1, winnr('$'), 'Scratch window leaked')
    call assert_equal(0, &l:conceallevel, 'Patch markers might be concealed')
endfunction

" The filename command must only report information: no cursor/view movement,
" buffer/register/search changes, highlight rebuilds, or interference with matches.
function! s:FileAt(row, expected) abort
    call cursor(a:row, 2)
    " Settle scrolling before comparing the command's display state.
    redraw!
    let state = [getpos('.'), winsaveview(), getreg('"'), getreg('0'), getreg('/'),
                \ v:searchforward, b:changedtick, &modified, getmatches()]
    let text = getline(1, '$')
    let rendered = deepcopy(get(get(b:, 'diff_patch_highlight_cache', {}), 'rendered', {}))
    call assert_equal(a:expected, trim(execute('DiffPatchHighlightFile')),
                \ 'Wrong source filename at patch line ' . a:row)
    call assert_equal(state, [getpos('.'), winsaveview(), getreg('"'), getreg('0'), getreg('/'),
                \ v:searchforward, b:changedtick, &modified, getmatches()],
                \ 'Filename command changed editor state')
    call assert_equal(text, getline(1, '$'), 'Filename command changed patch bytes')
    call assert_equal(rendered, get(get(b:, 'diff_patch_highlight_cache', {}), 'rendered', {}),
                \ 'Filename command rebuilt highlighting')
endfunction

let s:mixed = [
            \ 'diff --git a/lib.rs b/lib.rs', '--- a/lib.rs', '+++ b/lib.rs',
            \ '@@ -1,3 +1,3 @@', '-fn old() {', '+fn new() {',
            \ ' let value = 42; // context', ' }',
            \ 'diff --git a/main.py b/main.py', '--- a/main.py', '+++ b/main.py',
            \ '@@ -1 +1 @@', '-print("old")', '+print("new")', '-- ', '2.50.0']
call s:Open(s:mixed)
call assert_equal({'rust': 'vim', 'python': 'vim'}, b:diff_patch_highlight_backends)
call assert_equal('#e6ffec', s:ColorAt(6, 2, 'bg'), 'Added keyword background')
call assert_equal('#ffebe9', s:ColorAt(5, 2, 'bg'), 'Removed keyword background')
call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
            \ s:ColorAt(6, 2, 'fg'), 'Rust keyword foreground lost')
call assert_equal('#acf2bd', s:ColorAt(6, 5, 'bg'), 'Changed identifier not marked')
call assert_equal('#e6ffec', s:ColorAt(6, 8, 'bg'), 'Unchanged punctuation marked')
call assert_equal('#acf2bd', s:ColorAt(14, 9, 'bg'), 'Changed string not marked')
call assert_equal(synIDattr(synIDtrans(hlID('pythonString')), 'fg', 'gui'),
            \ s:ColorAt(14, 9, 'fg'), 'Python string foreground lost')
call assert_equal('', s:GroupAt(3, 1), 'File header painted as code')
call assert_equal('', s:GroupAt(15, 1), 'Mail footer painted as a deletion')
call assert_equal('', s:GroupAt(7, 1), 'Context marker changed')

" Headers, removed/added/context lines all belong to the same source file.
let s:filename_view = winsaveview()
for s:row in range(4, 8)
    call s:FileAt(s:row, 'lib.rs')
endfor
for s:row in range(12, 14)
    call s:FileAt(s:row, 'main.py')
endfor
for s:row in [1, 9, 15, 16]
    call s:FileAt(s:row, 'DiffPatchHighlight: cursor is not in a unified hunk')
endfor
call winrestview(s:filename_view)

" Matches are independent per window. Refresh/disable must preserve other owners.
let s:unrelated = matchadd('Search', 'NEVER_MATCH_THIS')
let s:unrelated_position = matchaddpos('Visual', [[1, 2, 1]], 3)
let s:foreign_matches = filter(getmatches(), 'v:val.group !~# "^DiffPatchSyntax_"')
let s:matches = len(getmatches())
DiffPatchHighlight
call assert_equal(s:matches, len(getmatches()), 'Refresh duplicated matches')
call assert_true(index(map(getmatches(), 'v:val.id'), s:unrelated) >= 0)
call assert_equal(s:foreign_matches,
            \ filter(getmatches(), 'v:val.group !~# "^DiffPatchSyntax_"'),
            \ "Refresh changed another owner's match options")
split
call assert_equal('#e6ffec', s:ColorAt(6, 2, 'bg'), 'New split lacks highlights')
DiffPatchHighlightDisable
for s:window in getwininfo()
    call assert_equal(0, len(filter(getmatches(s:window.winid),
                \ 'v:val.group =~# "^DiffPatchSyntax_"')), 'Disable missed a split')
endfor
DiffPatchHighlight
for s:window in getwininfo()
    call assert_true(len(filter(getmatches(s:window.winid),
                \ 'v:val.group =~# "^DiffPatchSyntax_"')) > 0, 'Enable missed a split')
endfor
DiffPatchHighlightDisable
close
call assert_equal(2, &l:conceallevel, 'Conceal setting not restored')
call assert_true(index(map(getmatches(), 'v:val.id'), s:unrelated) >= 0)
call matchdelete(s:unrelated)
call matchdelete(s:unrelated_position)
DiffPatchHighlight
call setline(6, '+fn fresh() {')
doautocmd TextChanged
call assert_equal('#acf2bd', s:ColorAt(6, 5, 'bg'), 'Edit did not refresh')
colorscheme desert
call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
            \ s:ColorAt(6, 2, 'fg'), 'Colorscheme did not refresh foreground')
colorscheme shine
highlight Normal guifg=#111111 guibg=#ffffff
highlight DiffAdd guifg=NONE guibg=#e6ffec
highlight DiffDelete guifg=NONE guibg=#ffebe9
call diff_patch_highlight#colors_changed()

" Parse sides separately: an old unterminated comment must not color added code.
call s:Open(['--- a/main.c', '+++ b/main.c', '@@ -1 +1 @@',
            \ '-/* unterminated', '+int value = 1;'])
call assert_equal(synIDattr(synIDtrans(hlID('cType')), 'fg', 'gui'),
            \ s:ColorAt(5, 2, 'fg'), 'Deleted comment leaked into added code')

" Zero-length sides, unknown languages, quoted paths, and no-newline markers.
call s:Open(['--- /dev/null', '+++ "b/new file.custom"', '@@ -0,0 +1 @@',
            \ '+hello', '\ No newline at end of file'])
call assert_equal('#e6ffec', s:ColorAt(4, 1, 'bg'))
call assert_equal('', s:GroupAt(5, 1))
call s:FileAt(4, '"new file.custom"')
let g:diff_patch_highlight_filetypes = {'custom': 'python'}
DiffPatchHighlight
call assert_equal('vim', b:diff_patch_highlight_backends.python)
call s:Open(['--- a/example.mjs', '+++ b/example.mjs', '@@ -1 +1 @@',
            \ '-const value = 1;', '+const value = 2;'])
call assert_equal('vim', b:diff_patch_highlight_backends.javascript)
call s:Open(['--- a/example.cjs', '+++ b/example.mts', '@@ -1 +1 @@',
            \ '-const value = 1;', '+const value: number = 2;'])
call assert_equal('vim', b:diff_patch_highlight_backends.javascript)
call assert_equal('vim', b:diff_patch_highlight_backends.typescript)
call s:Open(['--- a/example.cts', '+++ b/example.cts', '@@ -1 +1 @@',
            \ '-const value: number = 1;', '+const value: number = 2;'])
call assert_equal('vim', b:diff_patch_highlight_backends.typescript)
call s:Open(['--- a/gone.rs', '+++ /dev/null', '@@ -1 +0,0 @@', '-let gone = 1;'])
call assert_equal('#ffebe9', s:ColorAt(4, 1, 'bg'))
call s:FileAt(4, 'gone.rs')

" Multibyte identifiers use byte columns, including the one-byte patch prefix.
call s:Open(['--- a/lib.rs', '+++ b/lib.rs', '@@ -1 +1 @@',
            \ '-let café = 1;', '+let café = 2;'])
call assert_equal('#e6ffec', s:ColorAt(5, 6, 'bg'))
call assert_equal('#acf2bd', s:ColorAt(5, match(getline(5), '2') + 1, 'bg'))
call s:Open(['@@ -1 +1 @@', '-let old = 1;', '+let new = 1;'])
DiffPatchHighlight rust
call assert_equal('vim', b:diff_patch_highlight_backends.rust)
call s:FileAt(2, 'DiffPatchHighlight: filename unavailable for this hunk')

" Two changed words with unchanged source between them must stay separate.
call s:Open(['--- a/lib.rs', '+++ b/lib.rs', '@@ -1 +1 @@',
            \ '-let old = first + keep + left;', '+let fresh = second + keep + right;'])
call assert_equal('#e6ffec', s:ColorAt(5, match(getline(5), 'keep') + 1, 'bg'))
call assert_equal('#acf2bd', s:ColorAt(5, match(getline(5), 'right') + 1, 'bg'))
normal! 5Gyy
call assert_equal(getline(5) . "\n", getreg('"'), 'Yank lost the plus marker')

" Exercise the bounded comparison with hundreds of changed tokens in one line.
call s:Open(['--- a/data.unknown', '+++ b/data.unknown', '@@ -1 +1 @@',
            \ '-prefix ' . repeat('old ', 150) . 'suffix',
            \ '+prefix ' . repeat('new ', 150) . 'suffix'])
call assert_equal('#e6ffec', s:ColorAt(5, 2, 'bg'))
call assert_equal('#acf2bd', s:ColorAt(5, 9, 'bg'))

" A valid removed code line may itself resemble a file header.
call s:Open(['--- a/data.unknown', '+++ b/data.unknown', '@@ -1 +0,0 @@', '--- code'])
call assert_equal('#ffebe9', s:ColorAt(4, 2, 'bg'))

" Multiple hunks retain rename information, even when code resembles headers.
call s:Open(['--- a/old.unknown', '+++ b/new.unknown', '@@ -1,2 +1,2 @@',
            \ '--- code', '+++ code', ' context', '@@ -10 +10 @@', '-old', '+new'])
for s:row in range(3, 9)
    call s:FileAt(s:row, 'old.unknown -> new.unknown')
endfor

" Read fresh headers without refreshing highlighting, including while disabled.
DiffPatchHighlightDisable
call setline(1, '--- a/fresh.unknown')
call setline(2, '+++ b/fresh.unknown')
call s:FileAt(8, 'fresh.unknown')
call assert_true(b:diff_patch_highlight_disabled, 'Filename command enabled highlighting')
unlet! b:diff_patch_highlight_cache
call s:FileAt(4, 'fresh.unknown')
call assert_false(exists('b:diff_patch_highlight_cache'), 'Filename command created a render cache')

" Ordinary paths, spaces, Unicode, timestamps, and Git quoting are preserved.
for s:case in [
            \ ['--- src/plain.unknown', '+++ src/plain.unknown', 'src/plain.unknown'],
            \ ['--- a/café.unknown', '+++ b/café.unknown', 'café.unknown'],
            \ ["--- a/name with spaces.unknown\t2026-01-01", "+++ b/name with spaces.unknown\t2026-01-02", 'name with spaces.unknown'],
            \ ['--- "a/caf\303\251.unknown"', '+++ "b/caf\303\251.unknown"', '"caf\303\251.unknown"']]
    call s:Open([s:case[0], s:case[1], '@@ -1 +1 @@', '-old', '+new'])
    call s:FileAt(5, s:case[2])
endfor

" Missing headers in another file must not inherit the previous filename.
call s:Open(['diff --git a/first.unknown b/first.unknown',
            \ '--- a/first.unknown', '+++ b/first.unknown', '@@ -1 +1 @@', '-old', '+new',
            \ 'diff --git a/second.unknown b/second.unknown', '@@ -1 +1 @@', '-old', '+new'])
call s:FileAt(9, 'DiffPatchHighlight: filename unavailable for this hunk')
call s:Open(['diff --git a/image.png b/image.png', 'Binary files differ'])
call s:FileAt(2, 'DiffPatchHighlight: cursor is not in a unified hunk')
enew!
setlocal filetype=text
call assert_equal('DiffPatchHighlight: current buffer is not a diff',
            \ trim(execute('DiffPatchHighlightFile')))

" Tree-sitter is exercised when the local Neovim installation has a C parser.
if has('nvim')
    " Range overlap resolution must honor priority, query order, and gaps without
    " allocating a color entry for every byte covered by a capture.
    lua << EOF
local ranges = require('diff_patch_highlight.syntax_ranges')
assert(vim.deep_equal(ranges.resolve({
  {0, 12, 101, 100, 1}, {4, 8, 202, 200, 2}, {6, 10, 303, 95, 3},
}), {{0, 4, 101}, {4, 8, 202}, {8, 12, 101}}))
assert(vim.deep_equal(ranges.resolve({
  {2, 6, 101, 100, 1}, {4, 8, 202, 100, 2},
}), {{2, 4, 101}, {4, 8, 202}}))
assert(vim.deep_equal(ranges.resolve({
  {0, 3, 101, 100, 1}, {3, 6, 101, 100, 2},
}), {{0, 6, 101}}))
assert(vim.deep_equal(ranges.resolve({
  {0, 5, 101, 100, 1}, {3, 8, 202, 50, 2},
}), {{0, 5, 101}, {5, 8, 202}}))
if pcall(vim.treesitter.language.add, 'lua') then
  local text = "local text = '" .. string.rep('café🦀你好', 100) .. "'"
  local result = require('diff_patch_highlight.treesitter').highlight({text}, 'lua', {1})
  assert(result and #result[1] < 10, 'Long string produced dense per-byte data')
  for _, span in ipairs(result[1]) do
    assert(#span == 3 and span[1] < span[2], 'Expected compact syntax ranges')
  end
end
EOF
    let g:diff_patch_highlight_treesitter = 1
    call s:Open(['--- a/main.c', '+++ b/main.c', '@@ -1 +1 @@',
                \ '-int old = 1;', '+int fresh = 2;'])
    if luaeval("select(1, pcall(vim.treesitter.language.add, 'c'))")
        call assert_equal('treesitter', b:diff_patch_highlight_backends.c)
        call assert_notequal('#111111', s:ColorAt(5, 2, 'fg'), 'Tree-sitter type color missing')
    endif
    call assert_equal('#acf2bd', s:ColorAt(5, 6, 'bg'))
endif

" Check characters with two, three, and four UTF-8 bytes. Every emitted range
" must start/end on a complete character, never on a continuation byte.
call s:Open(['--- a/lib.rs', '+++ b/lib.rs', '@@ -1 +1 @@',
            \ '-let label = "café🦀你好 old";', '+let label = "café🦀你好 new";'])
let s:unicode_row = 5
let s:boundaries = {'1': 1}
let s:column = 1
for s:character in split(getline(s:unicode_row), '\zs')
    let s:column += strlen(s:character)
    let s:boundaries[s:column] = 1
endfor
for s:item in getmatches()
    for s:key in filter(keys(s:item), 'v:val =~# "^pos"')
        let s:position = s:item[s:key]
        if len(s:position) == 3 && s:position[0] == s:unicode_row
            call assert_true(has_key(s:boundaries, s:position[1]), 'Range split a Unicode character')
            call assert_true(has_key(s:boundaries, s:position[1] + s:position[2]),
                        \ 'Range ended inside a Unicode character')
        endif
    endfor
endfor
call assert_equal('#acf2bd', s:ColorAt(5, stridx(getline(5), 'new') + 1, 'bg'))

" Find known source text in a fixture without tying assertions to hunk offsets.
function! s:FixtureLine(needle, marker) abort
    let matches = []
    let lines = getline(1, '$')
    for row in range(len(lines))
        if strpart(lines[row], 0, 1) ==# a:marker && stridx(lines[row], a:needle) >= 0
            call add(matches, row + 1)
        endif
    endfor
    call assert_equal(1, len(matches), 'Expected unique fixture line: ' . a:needle)
    return empty(matches) ? 1 : matches[0]
endfunction

" Check source foregrounds independently of diff background groups. Specific
" syntax/capture groups are the oracle for comments, strings, and keywords.
function! s:FixtureForeground(needle, word, marker, filetype, vim_group, capture) abort
    let row = s:FixtureLine(a:needle, a:marker)
    let col = stridx(getline(row), a:word) + 1
    let group = a:vim_group
    if get(b:diff_patch_highlight_backends, a:filetype, '') ==# 'treesitter'
        let language = luaeval('vim.treesitter.language.get_lang(_A)', a:filetype)
        let group = '@' . a:capture . '.' . language
    endif
    let expected = synIDattr(synIDtrans(hlID(group)), 'fg', 'gui')
    call assert_false(empty(expected), 'Missing reference syntax group: ' . group)
    call assert_equal(expected, s:ColorAt(row, col, 'fg'),
                \ 'Source color lost in ' . a:needle)
endfunction

" Audit every changed line in a fixture, including lines far beyond the viewport.
" Whole-line matches must always have lower priority than code spans. This catches
" priority errors that appear only after more than eight positions are batched.
function! s:FixtureBackgrounds() abort
    let backgrounds = {}
    for item in getmatches()
        for key in filter(keys(item), 'v:val =~# "^pos"')
            let position = item[key]
            if len(position) == 1
                call assert_equal(-20, item.priority, 'Line background overrides source syntax')
                let backgrounds[position[0]] = synIDattr(synIDtrans(hlID(item.group)), 'bg', 'gui')
            endif
        endfor
    endfor
    let lines = getline(1, '$')
    for row in range(len(lines))
        let text = lines[row]
        if text =~# '^+++ \|^--- ' || text ==# '-- '
            call assert_equal('', s:GroupAt(row + 1, 1), 'Metadata was painted as code')
        elseif text =~# '^[-+]'
            let expected = strpart(text, 0, 1) ==# '+' ? '#e6ffec' : '#ffebe9'
            call assert_equal(expected, get(backgrounds, row + 1, ''),
                        \ 'Missing background at fixture line ' . (row + 1))
        endif
    endfor
endfunction

" Simulate real scrolling without calling the update function directly. Cursor
" motions change the viewport, then dispatch the installed scrolling event.
" Newly visible languages must appear, while revisiting a hunk reuses its cache.
let g:diff_patch_highlight_treesitter = 0
enew!
call setline(1, readfile(s:root . '/tests/fixtures/mixed-languages.patch'))
setlocal nomodified conceallevel=2
setfiletype diff
doautocmd BufWinEnter
normal! ggzt
call assert_equal(['rust'], sort(keys(b:diff_patch_highlight_backends)),
            \ 'Opening eagerly highlighted off-screen files')
let s:initial_hunks = len(b:diff_patch_highlight_cache.rendered)
let s:scroll_event = exists('##WinScrolled') ? 'WinScrolled' : 'CursorMoved'
let s:lua_row = s:FixtureLine('LUA_POLICY:', '+')
execute 'normal! ' . s:lua_row . 'Gzt'
redraw!
execute 'doautocmd ' . s:scroll_event
call assert_true(line('w0') > 1, 'Scroll did not move the viewport')
call s:FixtureForeground('LUA_POLICY:', 'LUA_POLICY', '+', 'lua', 'luaComment', 'comment')
call assert_true(len(b:diff_patch_highlight_cache.rendered) > s:initial_hunks,
            \ 'Scroll did not prepare the newly visible hunk')
let s:json_row = s:FixtureLine('"label": "café"', '+')
execute 'normal! ' . s:json_row . 'Gzt'
redraw!
execute 'doautocmd ' . s:scroll_event
call s:FixtureForeground('"label": "café"', 'café', '+', 'json', 'jsonString', 'string')
let s:prepared_hunks = len(b:diff_patch_highlight_cache.rendered)
normal! ggzt
redraw!
execute 'doautocmd ' . s:scroll_event
call assert_equal(s:prepared_hunks, len(b:diff_patch_highlight_cache.rendered),
            \ 'Scrolling back rebuilt an already prepared hunk')
call s:FixtureForeground('RETRY_WINDOW now describes', 'RETRY_WINDOW', '+',
            \ 'rust', 'rustCommentBlock', 'comment')

" These fixtures contain complete modules, not repeated one-line samples. Run
" all of them with Vim syntax, and again with Neovim's installed parsers enabled.
for s:treesitter in has('nvim') ? [0, 1] : [0]
    let g:diff_patch_highlight_treesitter = s:treesitter
    let s:lines = readfile(s:root . '/tests/fixtures/mixed-languages.patch')
    call assert_true(len(s:lines) > 300, 'Mixed-language example was shortened')
    call s:Open(s:lines)
    call assert_equal(['c', 'json', 'lua', 'python', 'rust'],
                \ sort(keys(b:diff_patch_highlight_backends)), 'A fixture file lost its language')
    call s:FixtureBackgrounds()
    call s:FixtureForeground('RETRY_WINDOW now describes', 'RETRY_WINDOW', '+',
                \ 'rust', 'rustCommentBlock', 'comment')
    call s:FixtureForeground('WHERE attempts < 8', 'WHERE', '+',
                \ 'rust', 'rustString', 'string')
    call s:FixtureForeground('retries: the maximum number', 'maximum', '+',
                \ 'python', 'pythonString', 'string')
    call s:FixtureForeground('BUFFER_POLICY: an exhausted buffer', 'BUFFER_POLICY', '+',
                \ 'c', 'cComment', 'comment')
    call s:FixtureForeground('LUA_POLICY:', 'LUA_POLICY', '+',
                \ 'lua', 'luaComment', 'comment')
    call s:FixtureForeground('DELIVERY_USAGE:', 'DELIVERY_USAGE', '+',
                \ 'lua', 'luaString2', 'string')
    let s:row = s:FixtureLine('WHERE attempts < 8', '+')
    call assert_equal('#acf2bd', s:ColorAt(s:row, stridx(getline(s:row), '8') + 1, 'bg'))
    call assert_equal('#e6ffec', s:ColorAt(s:row, stridx(getline(s:row), 'WHERE') + 1, 'bg'))
    normal! ggVGy
    call assert_equal(join(s:lines, "\n") . "\n", getreg('"'), 'Whole-patch yank changed markers')
    normal! Gzt
    let s:view = winsaveview()
    DiffPatchHighlight
    call assert_equal(s:view, winsaveview(), 'Refresh moved the patch viewport')
    call assert_equal(s:lines, getline(1, '$'), 'Refresh changed a long patch')

    let s:lines = readfile(s:root . '/tests/fixtures/long-c-hunk.patch')
    call assert_true(len(s:lines) > 200, 'Whole-module example was shortened')
    call s:Open(s:lines)
    call s:FixtureBackgrounds()
    call s:FixtureForeground('BUFFER_POLICY: an exhausted buffer', 'exhausted', '+',
                \ 'c', 'cComment', 'comment')
    call s:FixtureForeground('SERIALIZER_HELP: serialize a bounded list', 'SERIALIZER_HELP', '+',
                \ 'c', 'cString', 'string')
    call s:FixtureForeground('"status ready"', 'ready', '+', 'c', 'cString', 'string')
    if get(b:diff_patch_highlight_backends, 'c', '') ==# 'treesitter'
        " The C query captures this field's parent as a predicate helper. That
        " private capture must not erase the field's property foreground.
        call s:FixtureForeground('output->used += length;', 'used', ' ',
                    \ 'c', 'Normal', 'property')
    endif

    " A long, entirely added module reproduces the inconsistent comments and
    " keywords in the reported screenshot. Sample its beginning, middle, and end.
    let s:lines = readfile(s:root . '/tests/fixtures/added-rust-module.patch')
    call assert_true(len(s:lines) > 100, 'Added-module example was shortened')
    call s:Open(s:lines)
    call s:FixtureBackgrounds()
    call s:FixtureForeground('Delivery policy is shared', 'Delivery', '+',
                \ 'rust', 'rustCommentBlock', 'comment')
    call s:FixtureForeground('RETRY_WINDOW describes', 'RETRY_WINDOW', '+',
                \ 'rust', 'rustCommentBlock', 'comment')
    call s:FixtureForeground('pub fn enqueue', 'pub', '+', 'rust', 'rustKeyword', 'keyword')
    call s:FixtureForeground('pub fn deliver_next', 'pub', '+', 'rust', 'rustKeyword', 'keyword')
    call s:FixtureForeground('fn send_message', 'fn', '+', 'rust', 'rustKeyword', 'keyword.function')
    call s:FixtureForeground('WHERE attempts < 3', 'WHERE', '+', 'rust', 'rustString', 'string')
    call s:FixtureForeground('fn enqueue_retains', 'fn', '+', 'rust', 'rustKeyword', 'keyword.function')
endfor

" Git output has its own filetype and can be readonly/nonmodifiable. Highlight
" its hunks automatically without replacing Git syntax or changing patch bytes.
let g:diff_patch_highlight_treesitter = 0
let s:git_lines = ['commit 0123456789abcdef', 'Author: Example <example@example.invalid>', ''] + s:mixed
enew!
call setline(1, s:git_lines)
setlocal nomodified readonly nomodifiable conceallevel=2
let s:git_tick = b:changedtick
let s:git_registers = [getreg('"'), getreg('0')]
setfiletype git
doautocmd BufWinEnter
call assert_equal('git', &filetype)
call assert_equal('git', &syntax)
call assert_true(&readonly)
call assert_false(&modifiable)
call assert_equal(s:git_lines, getline(1, '$'))
call assert_equal(s:git_tick, b:changedtick)
call assert_equal(s:git_registers, [getreg('"'), getreg('0')])
call assert_equal('#e6ffec', s:ColorAt(9, 2, 'bg'), 'Git hunk was not highlighted automatically')
call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
            \ s:ColorAt(9, 2, 'fg'), 'Git hunk lost its source syntax')
call assert_equal('', s:GroupAt(1, 1), 'Commit metadata was painted as code')
call s:FileAt(9, 'lib.rs')
DiffPatchHighlightDisable
call assert_equal([], getmatches(), 'Disabling Git highlighting left matches')
call assert_equal(2, &l:conceallevel)
DiffPatchHighlight
call assert_equal('#e6ffec', s:ColorAt(9, 2, 'bg'), 'Git highlighting did not re-enable')

" Reloading a Git view in place must clear old hunks and preserve other matches.
let s:git_foreign = matchadd('Search', 'NEVER_MATCH_THIS')
setlocal modifiable
silent %delete _
call setline(1, ['tree 0123456789abcdef', '', 'Commit metadata only'])
setlocal nomodified nomodifiable
doautocmd User FugitiveObject
sleep 10m
call assert_false(exists('w:diff_patch_highlight'), 'Metadata-only Git view still owns highlights')
call assert_equal(2, &l:conceallevel)
call assert_equal([s:git_foreign], map(getmatches(), 'v:val.id'))
setlocal modifiable
call setline(1, s:git_lines)
setlocal nomodified nomodifiable
doautocmd User FugitivePager
sleep 10m
call assert_equal('#e6ffec', s:ColorAt(9, 2, 'bg'), 'Fugitive pager did not refresh the hunks')
DiffPatchHighlightDisable
call matchdelete(s:git_foreign)
enew!
call setline(1, ['commit 0123456789abcdef', '', 'Plain log without a patch'])
setlocal nomodified conceallevel=2
setfiletype git
doautocmd BufWinEnter
call assert_false(exists('w:diff_patch_highlight'), 'Plain Git log acquired code highlights')
call assert_equal(2, &l:conceallevel, 'Plain Git log conceal setting changed')

" A long history must not build an index/source records for its off-screen tail.
" Jump to a distant file in another split, then revisit the beginning to verify
" stable cache keys and independent matches across windows.
let s:history_block = ['commit 0123456789abcdef', '',
            \ 'diff --git a/src/middle.rs b/src/middle.rs',
            \ '--- a/src/middle.rs', '+++ b/src/middle.rs', '@@ -1 +1 @@',
            \ '-let old = 1;', '+let fresh = 2;']
let s:history = repeat(s:history_block, 5000) + [
            \ 'commit abcdef0123456789', '', 'diff --git a/src/end.rs b/src/end.rs',
            \ '--- a/src/end.rs', '+++ b/src/end.rs', '@@ -1 +1 @@',
            \ '-let old = 1;', '+let final = 2;']
enew!
call setline(1, s:history)
setlocal nomodified
setfiletype git
doautocmd BufWinEnter
call assert_equal(v:t_dict, type(b:diff_patch_highlight_cache.hunks), 'Git history used a full index')
call assert_true(len(b:diff_patch_highlight_cache.hunks) < 10, 'Opening indexed off-screen history')
call assert_equal('#e6ffec', s:ColorAt(8, 2, 'bg'), 'History opening missed its first hunk')
let s:history_initial = len(b:diff_patch_highlight_cache.rendered)
let s:history_window = win_getid()
split
normal! Gzb
redraw!
execute 'doautocmd ' . s:scroll_event
call assert_equal('#e6ffec', s:ColorAt(line('$'), 2, 'bg'), 'Distant history hunk has no background')
call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
            \ s:ColorAt(line('$'), 2, 'fg'), 'Distant history hunk has no Rust syntax')
call s:FileAt(line('$'), 'src/end.rs')
call assert_true(len(b:diff_patch_highlight_cache.rendered) > s:history_initial)
call assert_true(len(b:diff_patch_highlight_cache.hunks) < 10, 'Scroll indexed the omitted history')
call assert_true(len(getmatches(s:history_window)) > 0, 'Scrolling another split removed first-window highlights')
let s:history_prepared = len(b:diff_patch_highlight_cache.rendered)
close
normal! ggzt
redraw!
execute 'doautocmd ' . s:scroll_event
call assert_equal(s:history_prepared, len(b:diff_patch_highlight_cache.rendered),
            \ 'Revisiting history rebuilt earlier hunk highlights')
call assert_equal('#e6ffec', s:ColorAt(8, 2, 'bg'), 'Revisiting history lost its first hunk')
call s:FileAt(8, 'src/middle.rs')
call assert_equal(s:history, getline(1, '$'), 'Lazy history processing changed patch text')

" Repeated hunks in one file must reuse its real headers, even when removed
" or added source text resembles --- / +++ metadata.
enew!
call setline(1, ['diff --git a/old.unknown b/new.unknown',
            \ '--- a/old.unknown', '+++ b/new.unknown', '@@ -1,2 +1,2 @@',
            \ '--- code', '+++ code', ' context', '@@ -10 +10 @@', '-old', '+new'])
setlocal nomodified
setfiletype git
doautocmd BufWinEnter
call s:FileAt(10, 'old.unknown -> new.unknown')
call assert_equal('#e6ffec', s:ColorAt(10, 1, 'bg'), 'Git excerpt shifted its patch line numbers')

" Full preparation remains explicit and filename lookup works without a cache.
call s:Open(s:mixed)
setlocal filetype=git
DiffPatchHighlight!
call assert_false(b:diff_patch_highlight_cache.lazy, 'Full Git preparation still used sparse indexing')
call assert_equal(2, len(b:diff_patch_highlight_cache.hunks))
DiffPatchHighlightDisable
unlet! b:diff_patch_highlight_cache
call s:FileAt(14, 'main.py')
call assert_false(exists('b:diff_patch_highlight_cache'), 'Filename lookup created a render cache')

" Expanded status hunks omit file headers. Exact paths come from the staged
" and unstaged metadata, including spaces, deletions, and cross-language renames.
let s:status_lines = ['Head: master', '', 'Unstaged (2)', 'M src/main.rs',
            \ '@@ -1,2 +1,2 @@', '-let old = 1;', '+let current = 2;', ' // context',
            \ 'M tools/client.py', '@@ -1 +1 @@', '-print("old")', '+print("new")', '',
            \ 'Staged (3)', 'A new file.rs', '@@ -0,0 +1 @@', '+fn added() {}',
            \ 'D gone.rs', '@@ -1 +0,0 @@', '-fn gone() {}',
            \ 'R old.rs -> renamed.py', '@@ -1 +1 @@', '-let original = 1;', '+print("new")']
enew!
call setline(1, s:status_lines)
let b:fugitive_status = {'files': {
            \ 'Unstaged': {'src/main.rs': {'relative': ['src/main.rs']},
            \              'tools/client.py': {'relative': ['tools/client.py']}},
            \ 'Staged': {'new file.rs': {'relative': ['new file.rs']},
            \            'gone.rs': {'relative': ['gone.rs']},
            \            'old.rs -> renamed.py': {'relative': ['renamed.py', 'old.rs']}}}}
setlocal nomodified readonly nomodifiable conceallevel=2
let s:status_tick = b:changedtick
setfiletype fugitive
doautocmd BufWinEnter
call assert_equal('#e6ffec', s:ColorAt(7, 2, 'bg'), 'Status hunk was not highlighted automatically')
call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
            \ s:ColorAt(7, 2, 'fg'), 'Status hunk lacks Rust syntax')
call assert_equal('', s:GroupAt(4, 1), 'Status file entry was painted as code')
DiffPatchHighlight!
call s:FileAt(7, 'src/main.rs')
call s:FileAt(12, 'tools/client.py')
call s:FileAt(17, 'new file.rs')
call s:FileAt(20, 'gone.rs')
call s:FileAt(24, 'old.rs -> renamed.py')
call assert_equal(synIDattr(synIDtrans(hlID('pythonString')), 'fg', 'gui'),
            \ s:ColorAt(12, 9, 'fg'), 'Adjacent status files shared the wrong language')
call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
            \ s:ColorAt(23, 2, 'fg'), 'Status rename lost its old language')
call assert_equal(synIDattr(synIDtrans(hlID('pythonString')), 'fg', 'gui'),
            \ s:ColorAt(24, 9, 'fg'), 'Status rename lost its new language')
call assert_equal(s:status_lines, getline(1, '$'), 'Status adapter rewrote the buffer')
call assert_equal(s:status_tick, b:changedtick)
call assert_equal('fugitive', &filetype)
call assert_equal('fugitive', &syntax)
call assert_true(&readonly)
call assert_false(&modifiable)
call assert_false(&modified)
DiffPatchHighlightDisable
unlet! b:diff_patch_highlight_cache
call s:FileAt(24, 'old.rs -> renamed.py')
call assert_equal([], getmatches())
call assert_equal(2, &l:conceallevel)

" Collapsing in place removes old matches without requiring a window switch.
DiffPatchHighlight
setlocal modifiable
silent %delete _
call setline(1, ['Head: master', '', 'Unstaged (1)', 'M src/main.rs'])
setlocal nomodified nomodifiable
doautocmd TextChanged
call assert_equal([], getmatches(), 'Collapsed status entries retained code highlights')
call assert_equal(2, &l:conceallevel)

" Quoted synthetic headers preserve a literal tab in the metadata filename.
enew!
let s:tab_path = "tab\tname.rs"
call setline(1, ['Head: master', '', 'Unstaged (1)', 'M ' . s:tab_path,
            \ '@@ -1 +1 @@', '-let old = 1;', '+let fresh = 2;'])
let b:fugitive_status = {'files': {'Unstaged': {}, 'Staged': {}}}
let b:fugitive_status.files.Unstaged[s:tab_path] = {'relative': [s:tab_path]}
setlocal nomodified
setfiletype fugitive
doautocmd BufWinEnter
call s:FileAt(7, '"tab\tname.rs"')
call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
            \ s:ColorAt(7, 2, 'fg'), 'Tab in status filename broke language detection')

" Many collapsed file entries must not make status highlighting build a full
" index. Only the visible expanded file needs a parsed hunk and source records.
enew!
let s:status_many = ['Head: master', '', 'Unstaged (5001)', 'M src/main.rs',
            \ '@@ -1 +1 @@', '-let old = 1;', '+let fresh = 2;']
let s:status_files = {'src/main.rs': {'relative': ['src/main.rs']}}
for s:index in range(5000)
    let s:path = 'src/hidden_' . s:index . '.rs'
    call add(s:status_many, 'M ' . s:path)
    let s:status_files[s:path] = {'relative': [s:path]}
endfor
call setline(1, s:status_many)
let b:fugitive_status = {'files': {'Unstaged': s:status_files, 'Staged': {}}}
setlocal nomodified
setfiletype fugitive
doautocmd BufWinEnter
call assert_true(b:diff_patch_highlight_cache.lazy, 'Status listing used eager parsing')
call assert_equal(1, len(b:diff_patch_highlight_cache.hunks), 'Collapsed entries created hunk records')
call assert_equal('#e6ffec', s:ColorAt(7, 2, 'bg'), 'Large status listing missed its visible hunk')

" Missing metadata keeps diff backgrounds and reports unavailable filenames.
enew!
call setline(1, ['Head: master', '', 'Unstaged (1)', 'M unknown.rs',
            \ '@@ -1 +1 @@', '-let old = 1;', '+let fresh = 2;'])
setlocal nomodified
setfiletype fugitive
doautocmd BufWinEnter
call assert_equal('#e6ffec', s:ColorAt(7, 1, 'bg'), 'Missing metadata suppressed diff backgrounds')
call s:FileAt(7, 'DiffPatchHighlight: filename unavailable for this hunk')

" Optional checks load the real Fugitive plugin and use the runner's temporary
" history. No manual highlighting command is used to make either workflow work.
if !empty($PATCH_HIGHLIGHT_FUGITIVE_RTP)
    execute 'set runtimepath^=' . fnameescape($PATCH_HIGHLIGHT_FUGITIVE_RTP)
    runtime plugin/fugitive.vim
    execute 'edit ' . fnameescape($PATCH_HIGHLIGHT_FUGITIVE_REPO . '/main.rs')
    G log -2
    let s:git_started = reltime()
    while getline(1) !~# '^commit ' && reltimefloat(reltime(s:git_started)) < 5
        sleep 10m
    endwhile
    call assert_match('^commit ', getline(1), 'Fugitive log did not finish loading')
    call assert_equal('git', &filetype)
    call assert_equal([], getmatches(), 'Plain Fugitive log acquired code highlights')
    normal! gg
    execute "normal \<CR>"
    call assert_equal('commit', get(b:, 'fugitive_type', ''), 'Enter did not open the commit')
    call assert_equal('git', &filetype, 'Plugin replaced Fugitive commit filetype')
    call assert_true(&readonly)
    call assert_false(&modifiable)
    sleep 10m
    call assert_equal(1, b:diff_patch_highlight_generation, 'Fugitive commit rebuilt its index twice')
    let s:git_row = search('^+    let fresh = 2;', 'nw')
    call assert_true(s:git_row > 0, 'Commit view has no expected Rust addition')
    execute 'normal! ' . max([1, s:git_row]) . 'Gzt'
    redraw!
    execute 'doautocmd ' . s:scroll_event
    call assert_equal('#e6ffec', s:ColorAt(s:git_row, 6, 'bg'), 'Fugitive commit lacks diff background')
    call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
                \ s:ColorAt(s:git_row, 6, 'fg'), 'Fugitive commit lacks Rust syntax')
    call s:FileAt(s:git_row, 'main.rs')

    G log -p -2
    let s:git_started = reltime()
    while search('^+    let old = 1;', 'nw') == 0 && reltimefloat(reltime(s:git_started)) < 5
        sleep 10m
    endwhile
    call assert_equal('git', &filetype, 'Plugin replaced Fugitive log -p filetype')
    for s:git_text in ['fresh = 2;', 'old = 1;']
        let s:git_row = search('^+    let ' . s:git_text, 'nw')
        call assert_true(s:git_row > 0, 'Log -p is missing a commit hunk')
        execute 'normal! ' . max([1, s:git_row]) . 'Gzt'
        redraw!
        execute 'doautocmd ' . s:scroll_event
        call assert_equal('#e6ffec', s:ColorAt(s:git_row, 6, 'bg'), 'Log -p hunk lacks diff background')
        call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
                    \ s:ColorAt(s:git_row, 6, 'fg'), 'Log -p hunk lacks Rust syntax')
        call s:FileAt(s:git_row, 'main.rs')
    endfor
    sleep 10m
    call assert_equal(1, b:diff_patch_highlight_generation, 'Fugitive log -p rebuilt its index twice')
    " Fugitive's Enter mapping must still navigate from a hunk to its source.
    execute "normal \<CR>"
    call assert_equal('rust', &filetype, 'Fugitive source navigation was broken')
    call assert_equal([], filter(getmatches(), 'v:val.group =~# "^DiffPatchSyntax_"'),
                \ 'Git highlights leaked into the source buffer')

    " Use real status mappings to expand/collapse and move the change between
    " unstaged and staged sections. Batch scripts do not run idle TextChanged
    " events automatically, so dispatch those after the real mappings finish.
    " Leave the temporary fixture clean afterward.
    call writefile(['fn main() {', '    let status = 3;', '    println!("{status}");', '}'],
                \ $PATCH_HIGHLIGHT_FUGITIVE_REPO . '/main.rs')
    execute 'edit ' . fnameescape($PATCH_HIGHLIGHT_FUGITIVE_REPO . '/main.rs')
    G
    sleep 10m
    call assert_equal('fugitive', &filetype)
    call assert_equal([], getmatches(), 'Collapsed Fugitive status acquired code highlights')
    let s:status_maps = [maparg('=', 'n'), maparg('s', 'n'), maparg('u', 'n')]
    call search('^M main\.rs$', 'w')
    call feedkeys('=', 'xt')
    redraw!
    sleep 10m
    let s:status_row = search('^+    let status = 3;', 'nw')
    call assert_true(s:status_row > 0, 'Status expansion did not expose the expected change')
    execute 'normal! ' . max([1, s:status_row]) . 'Gzt'
    redraw!
    execute 'doautocmd ' . s:scroll_event
    call assert_equal('#e6ffec', s:ColorAt(s:status_row, 6, 'bg'), 'Expanded status lacks diff background')
    call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
                \ s:ColorAt(s:status_row, 6, 'fg'), 'Expanded status lacks Rust syntax')
    call s:FileAt(s:status_row, 'main.rs')
    call feedkeys('=', 'xt')
    redraw!
    doautocmd TextChanged
    sleep 10m
    call assert_equal(0, search('^@@ ', 'nw'), 'Status collapse left a hunk')
    call assert_equal([], getmatches(), 'Status collapse left code highlights')
    call search('^M main\.rs$', 'w')
    call feedkeys('=', 'xt')
    redraw!
    sleep 10m
    call search('^M main\.rs$', 'w')
    call feedkeys('s', 'xt')
    redraw!
    doautocmd TextChanged
    sleep 10m
    call assert_true(has_key(b:fugitive_status.files.Staged, 'main.rs'), 'Fugitive staging failed')
    call search('^M main\.rs$', 'w')
    if search('^@@ ', 'nw') == 0
        call feedkeys('=', 'xt')
    endif
    redraw!
    sleep 10m
    let s:status_row = search('^+    let status = 3;', 'nw')
    call assert_true(s:status_row > 0, 'Staged status expansion has no expected hunk')
    execute 'normal! ' . max([1, s:status_row]) . 'Gzt'
    redraw!
    execute 'doautocmd ' . s:scroll_event
    call assert_equal('#e6ffec', s:ColorAt(s:status_row, 6, 'bg'), 'Staged hunk has no diff background')
    call assert_equal(synIDattr(synIDtrans(hlID('rustKeyword')), 'fg', 'gui'),
                \ s:ColorAt(s:status_row, 6, 'fg'), 'Staged hunk has no Rust syntax')
    call s:FileAt(s:status_row, 'main.rs')
    call assert_equal(s:status_maps, [maparg('=', 'n'), maparg('s', 'n'), maparg('u', 'n')],
                \ 'Plugin replaced Fugitive status mappings')
    call search('^M main\.rs$', 'w')
    call feedkeys('u', 'xt')
    redraw!
    doautocmd TextChanged
    sleep 10m
    call assert_true(empty(b:fugitive_status.files.Staged), 'Fugitive unstaging failed')
    call assert_true(has_key(b:fugitive_status.files.Unstaged, 'main.rs'))
    call writefile(['fn main() {', '    let fresh = 2;', '    println!("{fresh}");', '}'],
                \ $PATCH_HIGHLIGHT_FUGITIVE_REPO . '/main.rs')
endif

if !empty(v:errors)
    call writefile(v:errors, $PATCH_HIGHLIGHT_TEST_ERRORS)
    cquit
endif
qa!
