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

if !empty(v:errors)
    call writefile(v:errors, $PATCH_HIGHLIGHT_TEST_ERRORS)
    cquit
endif
qa!
