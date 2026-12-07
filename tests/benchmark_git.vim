" Measure the automatic Git-view path without forcing the whole history through
" the parser. Reports stay in /tmp; the input text is never rewritten.
let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
execute 'set runtimepath^=' . fnameescape(s:root)
syntax on
filetype on
set background=light
colorscheme shine
let s:start = reltime()
execute 'edit ' . fnameescape($PATCH_HIGHLIGHT_BENCHMARK_PATCH)
setlocal filetype=git
let s:baseline = reltimefloat(reltime(s:start)) * 1000
let s:tick = b:changedtick
runtime plugin/diff_patch_highlight.vim
if !empty($PATCH_HIGHLIGHT_BENCHMARK_PROFILE)
    execute 'profile start ' . fnameescape($PATCH_HIGHLIGHT_BENCHMARK_PROFILE)
    profile func *
    profile file *diff-patch-highlight*
endif
let s:start = reltime()
DiffPatchHighlight
let s:cold = reltimefloat(reltime(s:start)) * 1000
let s:initial = len(b:diff_patch_highlight_cache.hunks)
let s:start = reltime()
call diff_patch_highlight#update()
let s:cached = reltimefloat(reltime(s:start)) * 1000
let s:start = reltime()
normal! Gzb
call diff_patch_highlight#update()
let s:scroll = reltimefloat(reltime(s:start)) * 1000
let s:after_scroll = len(b:diff_patch_highlight_cache.hunks)
let s:start = reltime()
normal! ggzt
call diff_patch_highlight#update()
let s:return = reltimefloat(reltime(s:start)) * 1000
let s:report = {'mode': 'git', 'patch': $PATCH_HIGHLIGHT_BENCHMARK_PATCH,
            \ 'lines': line('$'), 'baseline_ms': s:baseline, 'cold_ms': s:cold,
            \ 'cached_ms': s:cached, 'scroll_ms': s:scroll, 'return_ms': s:return,
            \ 'initial_hunks': s:initial, 'after_scroll_hunks': s:after_scroll,
            \ 'indexed_hunks': len(b:diff_patch_highlight_cache.hunks),
            \ 'rendered_hunks': len(b:diff_patch_highlight_cache.rendered)}
call assert_equal(s:tick, b:changedtick, 'Git benchmark changed patch text')
call assert_false(&modified, 'Git benchmark modified patch')
if !empty($PATCH_HIGHLIGHT_BENCHMARK_PROFILE)
    profile stop
endif
if !empty($PATCH_HIGHLIGHT_BENCHMARK_REPORT)
    call writefile([json_encode(s:report)], $PATCH_HIGHLIGHT_BENCHMARK_REPORT)
endif
if !empty(v:errors)
    echo join(v:errors, "\n")
    cquit
endif
qa!
