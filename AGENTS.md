# AGENTS.md

## Project overview

diffnotes.nvim adds file, line, and range notes to a [DiffBandit] diff and
persists them, then supports listing, jumping to, and exporting those notes as
Markdown. DiffBandit owns files, buffers, editing, and navigation; diffnotes owns
notes, presentation, persistence, and export.

## Engine

DiffBandit is the only diff backend and is an external actor: consume it via
`require('diffbandit')` getters and `User` events; never emit engine events.
Development source of truth is the local checkout at
`/Users/tkolleh/ws/diffbandit.nvim` (use it for API docs, configuration, and live
checks so uncommitted engine changes are included). Guard with
`pcall(require, "diffbandit")` and report a missing engine at ERROR level.

## Style conventions

- Functional Lua inspired by mini.nvim: small public modules, pure value
  transformations, private state at the edges.
- `require('diffnotes')` must not register mappings, start a timer, read a
  database, or open a tab. Setup side effects live behind an explicit `setup()`.
- Pure functions return new values; do not mutate parameters. Keep configuration
  and tab state private; getters return values, not live mutable tables.
- Prefer tagged shapes for results (a value plus a reason it is invalid).
- Extract private modules only when they acquire real callers and useful
  boundaries. Begin with one public module.

## Data safety (no automatic clear)

- Only `stdpath('data')/diffnotes/` is writable by this plugin.
- Never discover, open, migrate, or reset the predecessor's (review.nvim)
  databases as a side effect.
- No expiry by age. Only an explicit, confirmed `:DiffNotes clear` may delete a
  DiffNotes database; failure preserves visible notes and reports the error.
- Keep DuckDB calls short-lived: one CLI subprocess with a bounded timeout, no
  persistent connection or FFI binding; retry only on lock contention. Make write
  success observable before announcing a saved note.

## Domain model

`Note = {id, author, text, target}`. A target is `file(path)`,
`line(path, side, n)`, or `range(path, side, first, last)`; `side` is `left` or
`right`. A file note has no side or line. Normalize reversed selections once and
never combine "no line" with a magic line number.

## Commands (planned)

`:DiffNotes open` / `add` / `list` / `jump` / `export` / `close` / `clear`, plus
`commit`, `range`, and `merge-base` after the working-tree milestone.

[DiffBandit]: https://github.com/tkolleh/diffbandit.nvim
