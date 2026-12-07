" Source this in an already running editor while viewing a saved patch. It
" measures a real re-open and forced redraw with all current plugins/hooks.
" Reports go to temp files; the original patch and editor configuration are not
" written. Refuse modified buffers rather than discarding unsaved changes.
if &modified || empty(expand('%:p')) || !filereadable(expand('%:p'))
    echoerr 'Save the current patch before profiling its re-open.'
    finish
endif
if !has('profile')
    echoerr 'This editor was built without function profiling support.'
    finish
endif
let s:patch = expand('%:p')
let s:prefix = tempname() . '-diff-patch-highlight'
let s:view = winsaveview()
execute 'profile start ' . fnameescape(s:prefix . '.profile')
profile func *
profile file *
try
    let s:start = reltime()
    execute 'edit! ' . fnameescape(s:patch)
    let s:open_ms = reltimefloat(reltime(s:start)) * 1000
    call winrestview(s:view)
    let s:start = reltime()
    redraw!
    let s:redraw_ms = reltimefloat(reltime(s:start)) * 1000
    let s:start = reltime()
    call diff_patch_highlight#update()
    let s:cached_ms = reltimefloat(reltime(s:start)) * 1000
    let s:report = {'patch': s:patch, 'lines': line('$'), 'open_ms': s:open_ms,
                \ 'redraw_ms': s:redraw_ms, 'cached_ms': s:cached_ms,
                \ 'matches': len(getmatches()), 'version': v:version,
                \ 'backends': get(b:, 'diff_patch_highlight_backends', {})}
finally
    profile stop
endtry
call writefile([json_encode(s:report)], s:prefix . '.json')
echomsg json_encode(s:report)
echomsg 'Profile: ' . s:prefix . '.profile'
echomsg 'Report: ' . s:prefix . '.json'
