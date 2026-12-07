"""Profile file opening and actual Neovim grid redraw with a virtual UI.

Requires the optional pynvim Python package. Use --config to load the real editor
configuration, or omit it for a clean plugin-only reproduction. Reports and the
function profile stay in a temporary directory. This starts a separate editor;
it does not attach to or change an existing user session.
"""

import argparse
import json
import os
from pathlib import Path
import tempfile
import time

import pynvim


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("patch", type=Path)
    parser.add_argument("--config", default="NONE")
    parser.add_argument("--editor", default="nvim")
    parser.add_argument("--columns", type=int, default=160)
    parser.add_argument("--rows", type=int, default=65)
    parser.add_argument("--check-scrolling", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    output = Path(tempfile.mkdtemp(prefix="diff-patch-highlight-ui-"))
    os.environ["NVIM_LOG_FILE"] = str(output / "nvim.log")
    editor = pynvim.attach(
        "child",
        argv=[args.editor, "--embed", "--headless", "-u", args.config, "-i", "NONE", "-n"],
    )
    editor.ui_attach(args.columns, args.rows, rgb=True, ext_linegrid=True)
    # Fast APIs remain usable at startup prompts. Record startup messages below
    # and dismiss a prompt only in this disposable benchmark editor.
    for _ in range(100):
        if editor.api.get_mode()["blocking"]:
            editor.input("\r")
        else:
            break
        time.sleep(0.02)
    try:
        if args.config == "NONE":
            editor.options["runtimepath"] = str(root) + "," + editor.options["runtimepath"]
            editor.command("syntax on")
            editor.command("filetype on")
            editor.command("set background=light")
            editor.command("colorscheme shine")
            editor.command("runtime plugin/diff_patch_highlight.vim")
        startup_messages = editor.api.exec2("messages", {"output": True})["output"]
        # A small event trace distinguishes a cache miss during file loading from
        # an expensive screen redraw. No source text or per-byte data is logged.
        editor.exec_lua("""
            _G.diff_patch_profile_events = {}
            vim.api.nvim_create_autocmd({'FileType', 'BufReadPost', 'BufWinEnter'}, {
                callback = function(event)
                    local cache = vim.b[event.buf].diff_patch_highlight_cache or {}
                    table.insert(_G.diff_patch_profile_events, {
                        event = event.event, buffer = event.buf,
                        tick = vim.api.nvim_buf_get_changedtick(event.buf),
                        cache_tick = cache.tick or -1,
                        window = vim.api.nvim_get_current_win(),
                    })
                end,
            })
        """)
        editor.command("profile start " + editor.funcs.fnameescape(str(output / "open.profile")))
        editor.command("profile func *")
        editor.command("profile file *")
        started = time.perf_counter()
        editor.command("edit " + editor.funcs.fnameescape(str(args.patch.resolve())))
        opened = time.perf_counter()
        editor.command("redraw!")
        drawn = time.perf_counter()
        editor.command("profile stop")
        scroll_report = None
        if args.check_scrolling:
            # Real cursor motions and redraws must trigger the plugin's native
            # WinScrolled handler. This check does not dispatch it manually.
            snapshot = """
                local cache = vim.b.diff_patch_highlight_cache
                return {count = vim.tbl_count(cache.rendered), total = #cache.hunks,
                        selected = vim.w.diff_patch_highlight.selected}
            """
            initial = editor.exec_lua(snapshot)
            assert initial["count"] < initial["total"], "Opening prepared every hunk"
            target = editor.exec_lua("""
                local hunks = vim.b.diff_patch_highlight_cache.hunks
                return {row = hunks[#hunks].first, index = #hunks - 1}
            """)
            editor.command(f"normal! {target['row']}Gzt")
            editor.command("redraw!")
            for _ in range(100):
                after = editor.exec_lua(snapshot)
                if target["index"] in after["selected"]:
                    break
                time.sleep(0.01)
            assert target["index"] in after["selected"], "Scrolling did not activate the last hunk"
            assert after["count"] > initial["count"], "New hunk was not prepared"
            painted = editor.exec_lua("""
                local hunks = vim.b.diff_patch_highlight_cache.hunks
                local hunk = hunks[#hunks]
                local row
                for _, side in ipairs({'new', 'old'}) do
                    for _, record in ipairs(hunk[side]) do
                        if record[3] ~= ' ' then row = record[1]; break end
                    end
                    if row then break end
                end
                for _, match in ipairs(vim.fn.getmatches()) do
                    for index = 1, 8 do
                        local position = match['pos' .. index]
                        if position and position[1] == row then return true end
                    end
                end
                return false
            """)
            assert painted, "The newly visible hunk has no installed highlighting"
            editor.command("normal! ggzt")
            editor.command("redraw!")
            for _ in range(100):
                back = editor.exec_lua(snapshot)
                if 0 in back["selected"]:
                    break
                time.sleep(0.01)
            assert 0 in back["selected"], "Scrolling back did not activate the first hunk"
            assert back["count"] == after["count"], "Revisiting a hunk rebuilt its cache"
            scroll_report = {"initial_hunks": initial["count"], "after_scroll": after["count"],
                             "after_return": back["count"], "total_hunks": initial["total"]}
        report = {
            "patch": str(args.patch.resolve()),
            "config": args.config,
            "columns": args.columns,
            "rows": args.rows,
            "lines": editor.funcs.line("$"),
            "open_ms": (opened - started) * 1000,
            "redraw_ms": (drawn - opened) * 1000,
            "matches": len(editor.funcs.getmatches()),
            "backends": editor.current.buffer.vars.get("diff_patch_highlight_backends", {}),
            "startup_messages": startup_messages,
            "events": editor.exec_lua("return _G.diff_patch_profile_events"),
            "scroll_check": scroll_report,
        }
        (output / "report.json").write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(report, indent=2), flush=True)
        print("Profile:", output / "open.profile", flush=True)
    finally:
        try:
            editor.command("qa!")
        except EOFError:
            pass


if __name__ == "__main__":
    main()
