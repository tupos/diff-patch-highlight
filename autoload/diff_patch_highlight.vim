" Pipeline: index hunks -> reconstruct selected sides -> obtain syntax ranges ->
" combine source foregrounds with patch backgrounds -> install window matches.
" Only disposable scratch buffers are edited. The patch and registers are never
" rewritten, and all reported columns are byte offsets, matching Vim's APIs.
let s:busy = 0
let s:hunk_header = '^@@ -\d\+\%(,\(\d\+\)\)\? +\d\+\%(,\(\d\+\)\)\? @@'
let s:epoch = 0
let s:groups = {}
let s:style_groups = {}
let s:filetypes = {
            \ 'rs': 'rust', 'c': 'c', 'h': 'cpp', 'cc': 'cpp', 'cpp': 'cpp',
            \ 'cxx': 'cpp', 'hpp': 'cpp', 'hh': 'cpp', 'py': 'python',
            \ 'sh': 'sh', 'bash': 'sh', 'zsh': 'zsh', 'vim': 'vim', 'lua': 'lua',
            \ 'js': 'javascript', 'mjs': 'javascript', 'cjs': 'javascript',
            \ 'jsx': 'javascriptreact', 'ts': 'typescript', 'mts': 'typescript',
            \ 'cts': 'typescript', 'tsx': 'typescriptreact', 'json': 'json',
            \ 'yaml': 'yaml', 'yml': 'yaml',
            \ 'toml': 'toml', 'go': 'go', 'java': 'java', 'rb': 'ruby',
            \ 'html': 'html', 'css': 'css', 'sql': 'sql', 'cmake': 'cmake',
            \ 'md': 'markdown', 'Makefile': 'make', 'Dockerfile': 'dockerfile',
            \ 'CMakeLists.txt': 'cmake'}

" Honor colorscheme/user overrides; stronger word backgrounds have defaults for
" both light and dark themes. Ordinary line backgrounds reuse Vim's diff colors.
function! s:Defaults() abort
    highlight default link DiffPatchAdded DiffAdd
    highlight default link DiffPatchRemoved DiffDelete
    if &background ==# 'light'
        highlight default DiffPatchAddedText guibg=#acf2bd ctermbg=157
        highlight default DiffPatchRemovedText guibg=#ffcecb ctermbg=217
    else
        highlight default DiffPatchAddedText guibg=#285c37 ctermbg=22
        highlight default DiffPatchRemovedText guibg=#743434 ctermbg=52
    endif
endfunction

" Read a unified diff filename, excluding an optional timestamp. Quoted Git
" paths still expose their extension. Overrides may use extensions or basenames.
function! s:Filetype(header) abort
    let path = substitute(strpart(a:header, 4), '\t.*$', '', '')
    let path = substitute(path, '^"\|"$', '', 'g')
    let name = fnamemodify(path, ':t')
    let extension = fnamemodify(path, ':e')
    let overrides = get(g:, 'diff_patch_highlight_filetypes', {})
    let filetype = get(overrides, name, get(overrides, extension,
                \ get(s:filetypes, name, get(s:filetypes, extension, ''))))
    return type(filetype) == v:t_string && filetype =~# '^\w\+$' ? filetype : ''
endfunction

" Keep Git quoting/escapes as written, remove timestamps and conventional side
" prefixes, and treat /dev/null as an absent file rather than a filename.
function! s:Filename(header, side) abort
    let path = substitute(strpart(a:header, 4), '\t.*$', '', '')
    if path ==# '/dev/null'
        return ''
    endif
    return substitute(path, '^\("\?\)' . a:side . '/', '\1', '')
endfunction

" Tokens retain their original byte positions, including whitespace. This lets
" the word comparison map highlights back without rebuilding or normalizing text.
function! s:Tokens(text) abort
    let tokens = []
    let offset = 0
    while offset < strlen(a:text)
        let [text, start, end] = matchstrpos(a:text, '\w\+\|\s\+\|.', offset)
        call add(tokens, [text, start + 1, end - start])
        let offset = end
    endwhile
    return tokens
endfunction

" A bounded longest-common-subsequence comparison marks changed tokens while
" keeping unchanged words between edits unmarked. Very long lines use a cheaper
" prefix/suffix comparison instead of allocating an unbounded quadratic matrix.
function! s:ChangedWords(old, new) abort
    let old = s:Tokens(a:old)
    let new = s:Tokens(a:new)
    let old_end = len(old)
    let new_end = len(new)
    let old_same = repeat([0], old_end)
    let new_same = repeat([0], new_end)
    " Most replacement lines share indentation and a long prefix/suffix. Remove
    " those tokens from the quadratic comparison while retaining byte offsets.
    let begin = 0
    while begin < min([old_end, new_end]) && old[begin][0] ==# new[begin][0]
        let old_same[begin] = 1
        let new_same[begin] = 1
        let begin += 1
    endwhile
    while old_end > begin && new_end > begin && old[old_end - 1][0] ==# new[new_end - 1][0]
        let old_end -= 1
        let new_end -= 1
        let old_same[old_end] = 1
        let new_same[new_end] = 1
    endwhile
    let n = old_end - begin
    let m = new_end - begin
    if n * m <= 10000
        let matrix = map(range(n + 1), 'repeat([0], m + 1)')
        if n && m
            for i in reverse(range(n))
                for j in reverse(range(m))
                    let matrix[i][j] = old[begin + i][0] ==# new[begin + j][0]
                                \ ? matrix[i + 1][j + 1] + 1
                                \ : max([matrix[i + 1][j], matrix[i][j + 1]])
                endfor
            endfor
        endif
        let i = 0
        let j = 0
        while i < n && j < m
            if old[begin + i][0] ==# new[begin + j][0]
                let old_same[begin + i] = 1
                let new_same[begin + j] = 1
                let i += 1
                let j += 1
            elseif matrix[i + 1][j] >= matrix[i][j + 1]
                let i += 1
            else
                let j += 1
            endif
        endwhile
    endif
    return [filter(old, '!old_same[v:key]'), filter(new, '!new_same[v:key]')]
endfunction

" Save replacement pairs without computing word differences for off-screen
" hunks. Unpaired inserted/deleted lines keep their ordinary line background.
function! s:QueuePairs(removed, added, pairs) abort
    for i in range(min([len(a:removed), len(a:added)]))
        call add(a:pairs, [a:removed[i], a:added[i]])
    endfor
endfunction

" Hunk counts identify code boundaries, including zero-length sides and omitted
" counts (which mean one line). A removed line starting with '-- ' is therefore
" code inside a hunk, while Git's '-- ' mail footer is left alone outside it.
" Each side stores [patch line, source text without marker, original marker].
function! s:Parse(lines, ...) abort
    let offset = a:0 ? a:1 : 0
    let hunks = []
    let old_type = ''
    let new_type = ''
    let old_file = ''
    let new_file = ''
    let i = 0
    while i < len(a:lines)
        let text = a:lines[i]
        if text =~# '^diff '
            let old_type = ''
            let new_type = ''
            let old_file = ''
            let new_file = ''
        elseif text =~# '^--- '
            let old_type = s:Filetype(text)
            let old_file = s:Filename(text, 'a')
            let new_file = ''
        elseif text =~# '^+++ '
            let new_type = s:Filetype(text)
            let new_file = s:Filename(text, 'b')
        endif
        let header = matchlist(text, s:hunk_header)
        let i += 1
        if empty(header)
            continue
        endif
        let old_left = header[1] ==# '' ? 1 : str2nr(header[1])
        let new_left = header[2] ==# '' ? 1 : str2nr(header[2])
        let hunk = {'old': [], 'new': [], 'old_type': old_type, 'new_type': new_type,
                    \ 'first': i + offset, 'pairs': [], 'old_file': old_file, 'new_file': new_file}
        let removed = []
        let added = []
        while i < len(a:lines) && (old_left > 0 || new_left > 0)
            let text = a:lines[i]
            let marker = strpart(text, 0, 1)
            if marker ==# '\'
                let i += 1
                continue
            endif
            if marker !~# '^[ +\-]$'
                        \ || (marker !=# '+' && old_left <= 0)
                        \ || (marker !=# '-' && new_left <= 0)
                break
            endif
            let record = [i + 1 + offset, strpart(text, 1), marker]
            if marker !=# '+'
                call add(hunk.old, record)
                let old_left -= 1
            endif
            if marker !=# '-'
                call add(hunk.new, record)
                let new_left -= 1
            endif
            if marker ==# '-'
                call add(removed, record)
            elseif marker ==# '+'
                call add(added, record)
            else
                call s:QueuePairs(removed, added, hunk.pairs)
                let removed = []
                let added = []
            endif
            let i += 1
        endwhile
        call s:QueuePairs(removed, added, hunk.pairs)
        let hunk.last = i + offset
        call add(hunks, hunk)
    endwhile
    return hunks
endfunction

" Status buffers omit Git file headers. Read exact old/new paths from Fugitive's
" per-section metadata rather than splitting a displayed rename or quoted path.
" Section positions are collected once per buffer version with native searches.
function! s:StatusFile(cache, row) abort
    let records = get(get(b:, 'fugitive_status', {}), 'files', {})
    if !has_key(a:cache, 'sections')
        let a:cache.sections = {}
        for section in ['Unstaged', 'Staged']
            if empty(get(records, section, {}))
                continue
            endif
            call cursor(1, 1)
            let start = search('^' . section . ' (\d\++\=)$', 'cnW')
            if start
                let a:cache.sections[section] = start
            endif
        endfor
    endif
    call cursor(a:row, 1)
    let entry = search('^[A-Z?] ', 'bcnW')
    let file = {'first': entry, 'last': a:row, 'prefix': []}
    let heading = ''
    let nearest = 0
    for [section, start] in items(a:cache.sections)
        if start < entry && start > nearest
            let heading = section
            let nearest = start
        endif
    endfor
    let label = strpart(getline(entry), 2)
    let info = get(get(records, heading, {}), label, {})
    let paths = get(info, 'relative', [])
    if type(paths) != v:t_list || empty(paths)
                \ || type(paths[0]) != v:t_string || type(paths[-1]) != v:t_string
        return file
    endif
    let status = strpart(getline(entry), 0, 1)
    let old = status ==# 'A' ? '/dev/null' : 'a/' . paths[-1]
    let new = status ==# 'D' ? '/dev/null' : 'b/' . paths[0]
    for [marker, path] in [['--- ', old], ['+++ ', new]]
        " Quote control characters so a tab in a filename is not interpreted
        " as a timestamp. These temporary headers are never added to the buffer.
        if path =~# '[[:cntrl:]"\\]'
            let path = json_encode(path)
        endif
        call add(file.prefix, marker . path)
    endfor
    return file
endfunction

" Git and status views can be large. Use native searches to find headers
" around the viewport, then parse/cache nearby hunks. Dictionary keys
" are patch line numbers, so newly discovered hunks do not change existing IDs.
function! s:ViewHunks(cache, first, last) abort
    let view = winsaveview()
    let direction = v:searchforward
    try
        call cursor(a:first, 1)
        let previous = search(s:hunk_header, 'bcnW')
        let rows = previous ? [previous] : []
        let row = search(s:hunk_header, 'cnW', a:last)
        while row
            if empty(rows) || rows[-1] != row
                call add(rows, row)
            endif
            if row >= a:last
                break
            endif
            call cursor(row + 1, 1)
            let row = search(s:hunk_header, 'cnW', a:last)
        endwhile
        let hunks = []
        for row in rows
            if !has_key(a:cache.hunks, row)
                let header = matchlist(getline(row), s:hunk_header)
                let old_count = header[1] ==# '' ? 1 : str2nr(header[1])
                let new_count = header[2] ==# '' ? 1 : str2nr(header[2])
                " The sum bounds the body even when every line is replaced.
                " At most two Git no-newline markers can extend that body.
                let limit = min([line('$'), row + old_count + new_count + 2])
                if limit < a:first
                    continue
                endif
                call cursor(row, 1)
                let boundary = &filetype ==# 'fugitive'
                            \ ? '^@@\|^[A-Z?] \|^$' : '^@@\|^diff \|^commit '
                let next = search(boundary, 'nW', limit + 1)
                let last = next ? next - 1 : limit
                if last < a:first
                    continue
                endif
                let window = win_getid()
                let file = get(a:cache.files, window, {})
                " Read real Git headers or status metadata, so deleted text
                " resembling --- / +++ headers cannot change the file identity.
                if row < get(file, 'first', 1) || row > get(file, 'last', 0)
                    if &filetype ==# 'fugitive'
                        let file = s:StatusFile(a:cache, row)
                    else
                        let first = search('^diff --git ', 'bcnW')
                        let prefix = []
                        if first
                            call cursor(first, 1)
                            let first_hunk = search(s:hunk_header, 'nW', row)
                            let prefix = getline(first, first_hunk - 1)
                        endif
                        let file = {'first': first, 'last': row, 'prefix': prefix}
                    endif
                    let a:cache.files[window] = file
                endif
                " A following @@ header still belongs to this file. Remember
                " that boundary so sequential hunk visits reuse its headers.
                let file.last = max([file.last, next && getline(next) =~# '^@@ ' ? next : last])
                let parsed = s:Parse(file.prefix + getline(row, last), row - len(file.prefix) - 1)
                if empty(parsed)
                    continue
                endif
                let a:cache.hunks[row] = parsed[0]
            endif
            let hunk = a:cache.hunks[row]
            if hunk.first <= a:last && hunk.last >= a:first
                call add(hunks, hunk)
            endif
        endfor
        return hunks
    finally
        call winrestview(view)
        let v:searchforward = direction
    endtry
endfunction

" Report the source file without moving the cursor or running syntax work.
" Reuse known hunks or discover a Git hunk on demand. With a stale/absent cache,
" parse locally without enabling highlighting or installing matches.
function! diff_patch_highlight#file() abort
    if index(['diff', 'git', 'fugitive'], &filetype) < 0
        return 'DiffPatchHighlight: current buffer is not a diff'
    endif
    let row = line('.')
    let cache = get(b:, 'diff_patch_highlight_cache', {})
    let current = get(cache, 'tick', -1) == b:changedtick
    if &filetype !=# 'diff' && (!current || get(cache, 'lazy', 0))
        let index = current ? cache : {'hunks': {}, 'files': {}}
        let hunks = s:ViewHunks(index, row, row)
    else
        let hunks = current ? cache.hunks : s:Parse(getline(1, '$'))
    endif
    " Hunks are ordered and disjoint, so binary search avoids walking every
    " hunk each time the filename is requested in a large patch.
    let first = 0
    let last = len(hunks) - 1
    while first <= last
        let middle = (first + last) / 2
        let hunk = hunks[middle]
        if row < hunk.first
            let last = middle - 1
        elseif row > hunk.last
            let first = middle + 1
        else
            if !empty(hunk.old_file) && !empty(hunk.new_file)
                        \ && hunk.old_file !=# hunk.new_file
                return hunk.old_file . ' -> ' . hunk.new_file
            endif
            let filename = empty(hunk.new_file) ? hunk.old_file : hunk.new_file
            return empty(filename)
                        \ ? 'DiffPatchHighlight: filename unavailable for this hunk' : filename
        endif
    endwhile
    return 'DiffPatchHighlight: cursor is not in a unified hunk'
endfunction

" Prefer Neovim's installed Tree-sitter parser/queries. The fallback loads a
" language's normal syntax in a disposable scratch window without FileType
" events, avoiding formatters, LSP attachment, or buffer-specific user hooks.
" Parsing sides and hunks separately prevents deleted syntax or omitted source
" between hunks from leaking into the added code's syntax state.
function! s:Syntax(records, filetype, backends, old) abort
    let lines = map(copy(a:records), 'v:val[1]')
    if empty(lines) || empty(a:filetype)
        return map(lines, '[]')
    endif
    let needed = map(copy(a:records), '(!a:old || v:val[2] ==# "-") ? 1 : 0')
    if has('nvim') && get(g:, 'diff_patch_highlight_treesitter', 1)
        let result = luaeval("require('diff_patch_highlight.treesitter').highlight(_A[1], _A[2], _A[3])",
                    \ [lines, a:filetype, needed])
        if type(result) == v:t_list
            let a:backends[a:filetype] = 'treesitter'
            return result
        endif
    endif
    let original = win_getid()
    let sizes = winrestcmd()
    let view = winsaveview()
    let result = []
    noautocmd keepalt keepjumps botright 1new
    setlocal buftype=nofile bufhidden=wipe nobuflisted noswapfile nodiff
    try
        call setline(1, lines)
        execute 'runtime! syntax/' . a:filetype . '.vim'
        syntax sync fromstart
        let a:backends[a:filetype] = exists('b:current_syntax') ? 'vim' : 'plain'
        if has('nvim')
            " The native syntax API still requires point queries. Run the
            " character scan in Lua and return only its sparse color changes.
            return luaeval("require('diff_patch_highlight.syntax_ranges').vim_highlight(_A[1], _A[2])",
                        \ [lines, needed])
        endif
        for row in range(len(lines))
            " Old-side context is needed for parser state, but is painted from
            " the new side. Let synID() scan it without collecting unused IDs.
            if !needed[row]
                call add(result, [])
                continue
            endif
            let spans = []
            let column = 0
            let start = 0
            let previous = 0
            let raw_previous = -1
            " split() iterates complete Unicode characters. Columns advance by
            " each character's UTF-8 length because syntax/match APIs use bytes.
            for character in split(lines[row], '\zs')
                let raw = synID(row + 1, column + 1, 1)
                if raw != raw_previous
                    let id = synIDtrans(raw)
                    if id != previous
                        if previous
                            call add(spans, [start, column, previous])
                        endif
                        let start = column
                        let previous = id
                    endif
                    let raw_previous = raw
                endif
                let column += strlen(character)
            endfor
            if previous
                call add(spans, [start, column, previous])
            endif
            call add(result, spans)
        endfor
    finally
        noautocmd close!
        call win_gotoid(original)
        execute 'silent! ' . sizes
        call winrestview(view)
    endtry
    return result
endfunction

" Highlight commands require an explicit NONE when an attribute is unset.
function! s:Color(id, name, mode) abort
    let color = synIDattr(a:id, a:name, a:mode)
    return empty(color) ? 'NONE' : color
endfunction

" Match highlighting overrides normal syntax. Generate a combined group with
" the source's foreground/style and the patch's background, rather than covering
" source syntax with a single red/green foreground. Cache groups for reuse.
function! s:Group(id, kind) abort
    let id = a:id ? synIDtrans(a:id) : synIDtrans(hlID('Normal'))
    let key = id . '_' . a:kind
    if has_key(s:groups, key)
        return s:groups[key]
    endif
    let name = 'DiffPatchSyntax_' . key
    let background = empty(a:kind) ? id : synIDtrans(hlID('DiffPatch' . a:kind))
    let command = ''
    for mode in ['gui', 'cterm']
        let styles = filter(['bold', 'italic', 'underline', 'undercurl', 'reverse', 'strikethrough'],
                    \ 'synIDattr(id, v:val, mode) ==# "1"')
        let command .= ' ' . mode . '=' . (empty(styles) ? 'NONE' : join(styles, ','))
        let foreground = s:Color(id, 'fg', mode)
        if foreground ==# 'NONE'
            let foreground = s:Color(synIDtrans(hlID('Normal')), 'fg', mode)
        endif
        let command .= ' ' . mode . 'fg=' . foreground
        let bg = s:Color(background, 'bg', mode)
        if empty(a:kind) && bg ==# 'NONE'
            let bg = s:Color(synIDtrans(hlID('Normal')), 'bg', mode)
        endif
        let command .= ' ' . mode . 'bg=' . bg
    endfor
    let command .= ' guisp=' . s:Color(id, 'sp', 'gui')
    " Different capture IDs often describe exactly the same visible style.
    " Reuse that style so implicit Normal spans need no extra editor matches.
    if has_key(s:style_groups, command)
        let name = s:style_groups[command]
    else
        execute 'highlight ' . name . command
        let s:style_groups[command] = name
    endif
    let s:groups[key] = name
    return name
endfunction

" Group positions to keep the number of matchaddpos() calls small.
function! s:Add(positions, group, position) abort
    if !has_key(a:positions, a:group)
        let a:positions[a:group] = []
    endif
    call add(a:positions[a:group], a:position)
endfunction

" Map source ranges back to patch columns with a one-byte offset for the marker.
" Context is painted from the new side only. Runs are split when either source
" syntax or the stronger changed-word background changes.
function! s:Paint(records, syntax, old, changes, positions) abort
    for row in range(len(a:records))
        let [lnum, text, marker] = a:records[row]
        if a:old && marker !=# '-'
            continue
        endif
        let kind = marker ==# '+' ? 'Added' : marker ==# '-' ? 'Removed' : ''
        let base = s:Group(0, kind)
        if !empty(kind)
            call s:Add(a:positions, base, lnum)
        endif
        let changed = get(a:changes, lnum, [])
        let spans = a:syntax[row]
        let length = strlen(text)
        if !length
            continue
        endif
        " Only source/word endpoints are needed. Gaps use the existing Normal
        " foreground or the full-line diff background, not redundant span data.
        let boundaries = [0, length]
        for span in spans
            call add(boundaries, span[0])
            call add(boundaries, span[1])
        endfor
        for token in changed
            call add(boundaries, token[1] - 1)
            call add(boundaries, token[1] - 1 + token[2])
        endfor
        let boundaries = uniq(sort(boundaries, 'n'))
        let syntax_index = 0
        let token_index = 0
        let previous = ''
        let start = 0
        for col in boundaries
            if col == length
                break
            endif
            while syntax_index < len(spans) && col >= spans[syntax_index][1]
                let syntax_index += 1
            endwhile
            let id = syntax_index < len(spans) && col >= spans[syntax_index][0]
                        \ ? spans[syntax_index][2] : 0
            while token_index < len(changed)
                        \ && col + 1 >= changed[token_index][1] + changed[token_index][2]
                let token_index += 1
            endwhile
            let current_kind = kind
            if token_index < len(changed) && col + 1 >= changed[token_index][1]
                let current_kind .= 'Text'
            endif
            let group = s:Group(id, current_kind)
            " Different syntax IDs may link to the same foreground/style.
            " Keep such adjacent runs together to avoid extra window matches.
            if group !=# previous
                if !empty(previous) && previous !=# base
                    call s:Add(a:positions, previous, [lnum, start + 2, col - start])
                endif
                let previous = group
                let start = col
            endif
        endfor
        if !empty(previous) && previous !=# base
            call s:Add(a:positions, previous, [lnum, start + 2, length - start])
        endif
    endfor
endfunction

" Remove only this plugin's window matches and restore the previous conceal
" setting; unrelated search/match highlighting belongs to its original owner.
function! s:Clear() abort
    if !exists('w:diff_patch_highlight')
        return
    endif
    " Avoid searching the full match list once per owned ID, and avoid repeated
    " individual deletions. Bulk restoration preserves other owners' IDs/options.
    let owned = {}
    for id in w:diff_patch_highlight.matches
        let owned[id] = 1
    endfor
    call setmatches(filter(getmatches(), '!has_key(owned, v:val.id)'))
    let &l:conceallevel = w:diff_patch_highlight.conceallevel
    unlet w:diff_patch_highlight
endfunction

" Index the patch once, then compute syntax/word ranges only for visible hunks.
" Cache each hunk per buffer and install only the current window's hunk matches.
" Buffer/theme changes invalidate the cache. The busy guard protects scratch
" windows, and a generation distinguishes an explicit refresh from old matches.
function! diff_patch_highlight#update(...) abort
    if s:busy
        return
    endif
    if index(['diff', 'git', 'fugitive'], &filetype) < 0 || get(b:, 'diff_patch_highlight_disabled', 0)
        call s:Clear()
        return
    endif
    let tick = b:changedtick
    let full = a:0 && a:1
    let s:busy = 1
    try
        call s:Defaults()
        let cache = get(b:, 'diff_patch_highlight_cache', {})
        if get(cache, 'tick', -1) != tick || get(cache, 'epoch', -1) != s:epoch
                    \ || (full && get(cache, 'lazy', 0) && &filetype ==# 'git')
            let b:diff_patch_highlight_generation = get(b:, 'diff_patch_highlight_generation', 0) + 1
            let lazy = &filetype ==# 'fugitive' || (&filetype ==# 'git' && !full)
            let cache = {'tick': tick, 'epoch': s:epoch, 'lazy': lazy,
                        \ 'hunks': lazy ? {} : s:Parse(getline(1, '$')), 'files': {},
                        \ 'rendered': {}, 'generation': b:diff_patch_highlight_generation}
            let b:diff_patch_highlight_cache = cache
            let b:diff_patch_highlight_backends = {}
        endif
        let selected = []
        let selected_hunks = []
        let first = line('w0')
        " A pending first redraw may not yet have a reliable w$ value.
        let last = max([line('w$'), first + winheight(0) - 1])
        let scope_first = full ? 1 : first
        let scope_last = full ? line('$') : last
        let hunks = cache.lazy ? s:ViewHunks(cache, scope_first, scope_last) : cache.hunks
        for index in range(len(hunks))
            let hunk = hunks[index]
            if full || (hunk.first <= last && hunk.last >= first)
                let key = cache.lazy ? hunk.first : index
                call add(selected, key)
                call add(selected_hunks, [key, hunk])
            endif
        endfor
        " Git metadata needs no matches or conceal override, even when the
        " same history has cached code highlights elsewhere.
        if &filetype !=# 'diff' && empty(selected)
            call s:Clear()
            return
        endif
        let state = get(w:, 'diff_patch_highlight', {})
        if get(state, 'buffer', -1) == bufnr() && get(state, 'generation', -1) == cache.generation
                    \ && get(state, 'selected', []) == selected
            return
        endif
        call s:Clear()
        let positions = {}
        let forced = get(b:, 'diff_patch_highlight_filetype', '')
        for [index, hunk] in selected_hunks
            if !has_key(cache.rendered, index)
                let changes = {}
                for pair in hunk.pairs
                    let [old, new] = s:ChangedWords(pair[0][1], pair[1][1])
                    let changes[pair[0][0]] = old
                    let changes[pair[1][0]] = new
                endfor
                let hunk_positions = {}
                for side in ['old', 'new']
                    if side ==# 'old' && empty(filter(copy(hunk.old), 'v:val[2] ==# "-"'))
                        continue
                    endif
                    let filetype = empty(forced) ? hunk[side . '_type'] : forced
                    let syntax = s:Syntax(hunk[side], filetype, b:diff_patch_highlight_backends, side ==# 'old')
                    call s:Paint(hunk[side], syntax, side ==# 'old', changes, hunk_positions)
                endfor
                let cache.rendered[index] = hunk_positions
            endif
            for [group, entries] in items(cache.rendered[index])
                if !has_key(positions, group)
                    let positions[group] = []
                endif
                call extend(positions[group], entries)
            endfor
        endfor
        let w:diff_patch_highlight = {'buffer': bufnr(), 'generation': cache.generation,
                    \ 'selected': selected,
                    \ 'matches': [], 'conceallevel': &l:conceallevel}
        setlocal conceallevel=0
        for [group, entries] in items(positions)
            " A source span with Normal colors can share a group with its line
            " background. Never mix their positions in one match: the priority
            " applies to the entire match, not just its first position.
            let lines = filter(copy(entries), 'type(v:val) == v:t_number')
            let spans = filter(copy(entries), 'type(v:val) == v:t_list')
            for [priority, batch] in [[-20, lines], [-10, spans]]
                if empty(batch)
                    continue
                endif
                for start in range(0, len(batch) - 1, 8)
                    call add(w:diff_patch_highlight.matches,
                                \ matchaddpos(group, batch[start : start + 7], priority))
                endfor
            endfor
        endfor
    finally
        let s:busy = 0
    endtry
endfunction

" FileType is raised during file loading, before the final buffer tick increment.
" Mark the buffer enabled without building its highlights against that early tick.
function! diff_patch_highlight#schedule() abort
    let b:diff_patch_highlight_disabled = 0
    unlet! b:diff_patch_highlight_cache
    call s:Clear()
    call diff_patch_highlight#defer()
endfunction

" Queue one refresh for this buffer after file loading settles. Fugitive's
" object/pager events use this without re-enabling a disabled buffer or clearing
" its cache, so BufWinEnter and the idle callback can reuse the same results.
function! diff_patch_highlight#defer() abort
    if index(['diff', 'git', 'fugitive'], &filetype) >= 0 && !get(b:, 'diff_patch_highlight_pending', 0)
        let b:diff_patch_highlight_pending = 1
        call timer_start(0, function('s:Scheduled', [bufnr()]))
    endif
endfunction

" A manual :setfiletype diff has no subsequent BufWinEnter event. The idle
" callback handles that case; normal file opening has already painted once.
function! s:Scheduled(buffer, timer) abort
    if !bufexists(a:buffer)
        return
    endif
    call setbufvar(a:buffer, 'diff_patch_highlight_pending', 0)
    for window in getwininfo()
        if window.bufnr == a:buffer && window.tabnr == tabpagenr()
            call win_execute(window.winid, 'call diff_patch_highlight#update()')
        endif
    endfor
endfunction

" Explicit refresh also accepts a syntax filetype for patches without filenames.
function! diff_patch_highlight#enable(...) abort
    if a:0 && !empty(a:1)
        if a:1 !~# '^\w\+$'
            echoerr 'DiffPatchHighlight: expected a syntax filetype'
            return
        endif
        let b:diff_patch_highlight_filetype = a:1
    endif
    let b:diff_patch_highlight_disabled = 0
    unlet! b:diff_patch_highlight_cache
    call s:Clear()
    let full = a:0 > 1 && a:2
    call diff_patch_highlight#update(full)
    for window in getwininfo()
        if window.bufnr == bufnr()
            call win_execute(window.winid, 'call diff_patch_highlight#update(' . full . ')')
        endif
    endfor
endfunction

" Disabling is buffer-local and clears every window displaying that buffer.
function! diff_patch_highlight#disable() abort
    let b:diff_patch_highlight_disabled = 1
    for window in getwininfo()
        if window.bufnr == bufnr()
            call win_execute(window.winid, 'call diff_patch_highlight#update()')
        endif
    endfor
endfunction

" Rebuild combined groups from the new palette. Other tabs refresh on WinEnter.
function! diff_patch_highlight#colors_changed() abort
    let s:epoch += 1
    let s:groups = {}
    let s:style_groups = {}
    call s:Defaults()
    for window in gettabinfo(tabpagenr())[0].windows
        call win_execute(window, 'call diff_patch_highlight#update()')
    endfor
endfunction
