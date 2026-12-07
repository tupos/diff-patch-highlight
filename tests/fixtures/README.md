# Longer patch examples

These fixtures use self-contained example source code. They are suitable for
manual review in Vim/Neovim as well as automated integration tests.

- **mixed-languages.patch** combines Rust, Python, C, Lua, and JSON across six
  files and thirteen hunks. It includes multiline comments and strings, a Rust
  raw string, a continued C preprocessor definition, Unicode text, a filename
  containing spaces, new files, a deleted file, and a mail-style patch footer.
- **long-c-hunk.patch** contains a complete serializer module in one hunk, with
  more than 200 source lines. Changes near the beginning, middle, and end check
  that syntax colors remain correct beyond the first batch of highlight positions.
- **added-rust-module.patch** adds a whole Rust worker module. It checks consistent
  keyword and comment colors throughout a long addition, while preserving each
  literal plus marker.

The tests check source foregrounds, backgrounds on every changed line, stronger
changed-word backgrounds, whole-patch yanks, and viewport preservation. Both Vim
syntax and installed Neovim Tree-sitter parsers are exercised.

Run the following shell commands from the plugin repository's root directory,
which contains the top-level README.md.

Regenerate the checked-in patches when intentionally updating the source examples:

    python3 tests/fixtures/generate.py

Validate their unified diff structure without applying them:

    git apply --numstat tests/fixtures/mixed-languages.patch
    git apply --numstat tests/fixtures/long-c-hunk.patch
    git apply --numstat tests/fixtures/added-rust-module.patch
