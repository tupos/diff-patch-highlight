" Unified patch highlighting for Vim and Neovim. Keep startup lightweight;
" the parser and rendering code are loaded only when a diff buffer needs them.
if exists('g:loaded_diff_patch_highlight')
    finish
endif
let g:loaded_diff_patch_highlight = 1

command! -bang -nargs=? DiffPatchHighlight call diff_patch_highlight#enable(<q-args>, <bang>0)
command! DiffPatchHighlightDisable call diff_patch_highlight#disable()
command! DiffPatchHighlightFile echo diff_patch_highlight#file()

augroup diff_patch_highlight
    autocmd!
    " FileType runs before the file-read changedtick settles. Prepare here,
    " then paint at BufWinEnter (or an idle timer for manual filetype changes).
    autocmd FileType diff,git,fugitive call diff_patch_highlight#schedule()
    " Fugitive can finish loading or reload Git output in an existing window.
    " Wait for the final file-read tick rather than rebuilding twice.
    autocmd User FugitiveObject,FugitivePager,FugitiveIndex call diff_patch_highlight#defer()
    " Matches belong to windows, so opening the same patch in another split
    " needs its own matches even when the buffer's cached syntax is unchanged.
    autocmd BufWinEnter,WinEnter,TextChanged,TextChangedI *
                \ call diff_patch_highlight#update()
    autocmd ColorScheme * call diff_patch_highlight#colors_changed()
    if exists('##WinScrolled')
        autocmd WinScrolled * call diff_patch_highlight#update()
    else
        autocmd CursorMoved * call diff_patch_highlight#update()
    endif
    if exists('##WinResized')
        autocmd WinResized * call diff_patch_highlight#update()
    endif
augroup END
