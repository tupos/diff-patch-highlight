" Run in a clean editor to measure the plugin separately from startup/plugins.
" PATCH_HIGHLIGHT_BENCHMARK_PATCH selects a patch; the added Rust fixture is the
" default. Optional PROFILE/REPORT paths write detailed timings and JSON to /tmp.
let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
execute 'set runtimepath^=' . fnameescape(s:root)
syntax on
filetype on
set background=light
colorscheme shine
highlight DiffAdd guifg=NONE guibg=#e6ffec ctermbg=194
highlight DiffDelete guifg=NONE guibg=#ffebe9 ctermbg=224
let s:patch = empty($PATCH_HIGHLIGHT_BENCHMARK_PATCH)
            \ ? s:root . '/tests/fixtures/added-rust-module.patch'
            \ : $PATCH_HIGHLIGHT_BENCHMARK_PATCH
let s:start = reltime()
execute 'edit ' . fnameescape(s:patch)
if &filetype !=# 'diff'
    setlocal filetype=diff
endif
let s:baseline = reltimefloat(reltime(s:start)) * 1000
runtime plugin/diff_patch_highlight.vim
if !empty($PATCH_HIGHLIGHT_BENCHMARK_PROFILE)
    execute 'profile start ' . fnameescape($PATCH_HIGHLIGHT_BENCHMARK_PROFILE)
    profile func *
    profile file *diff-patch-highlight*
endif
let s:original = getline(1, '$')
let s:start = reltime()
DiffPatchHighlight!
let s:cold = reltimefloat(reltime(s:start)) * 1000
let s:start = reltime()
call diff_patch_highlight#update(1)
let s:cached = reltimefloat(reltime(s:start)) * 1000
let s:start = reltime()
DiffPatchHighlight!
let s:refresh = reltimefloat(reltime(s:start)) * 1000
let s:matches = len(getmatches())
let s:backends = b:diff_patch_highlight_backends
let s:start = reltime()
DiffPatchHighlightDisable
let s:disable = reltimefloat(reltime(s:start)) * 1000
let s:report = {'patch': s:patch, 'lines': line('$'), 'baseline_ms': s:baseline,
            \ 'cold_ms': s:cold, 'cached_ms': s:cached, 'refresh_ms': s:refresh,
            \ 'disable_ms': s:disable, 'matches': s:matches, 'backends': s:backends}
call assert_equal(s:original, getline(1, '$'), 'Benchmark changed patch text')
call assert_false(&modified, 'Benchmark modified patch')
if !empty($PATCH_HIGHLIGHT_BENCHMARK_PROFILE)
    profile stop
endif
if !empty($PATCH_HIGHLIGHT_BENCHMARK_REPORT)
    call writefile([json_encode(s:report)], $PATCH_HIGHLIGHT_BENCHMARK_REPORT)
endif
echo json_encode(s:report)
if !empty(v:errors)
    echo join(v:errors, "\n")
    cquit
endif
qa!
