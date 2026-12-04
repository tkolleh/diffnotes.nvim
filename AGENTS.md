# AGENTS.md

## Project overview

hunknotes.nvim adds file, line, and range notes on diffs in Neovim and
persists them, then supports browsing, jumping to, resolving, and exporting
those notes as Markdown. DiffBandit owns files, buffers, editing, and
navigation; hunknotes owns notes, presentation, persistence, and export.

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
- `require('hunknotes')` must not register mappings, start a timer, read a
  database, or open a tab. Setup side effects live behind an explicit `setup()`.
- Pure functions return new values; do not mutate parameters. Keep configuration
  and tab state private; getters return values, not live mutable tables.
- Prefer tagged shapes for results (a value plus a reason it is invalid).
- Extract private modules only when they acquire real callers and useful
  boundaries. Begin with one public module.

## Data safety (no automatic clear)

- Only `stdpath('data')/hunknotes/` is writable by this plugin.
- Notes are stored in one `<project_id>.db` (schema v3) per Git project; the
  project identity is canonical (realpath; common Git dir so worktrees share,
  unrelated roots never merge).
- Never discover, open, migrate, or reset the predecessor's (review.nvim)
  databases as a side effect.
- No expiry by age. Only an explicit, confirmed `:HunkNotes clear` may delete a
  hunknotes database, and clear is **project-wide**: it deletes ALL notes of the
  project across every branch and commit. Failure preserves visible notes and
  reports the error.
- Legacy data-directory migration: once per session, if the legacy
  `stdpath('data')/diffnotes/` directory exists and the hunknotes one does not,
  ask once whether to move it (default: No); confirmation renames the
  directory. Never automatic; never touches other directories or review.nvim
  data; failures are reported and never described as a successful migration.
- Authorized exception: a one-time, user-authorized v3 initialization cleanup
  for the current project may delete only recognized legacy scoped
  `.db`/`.db.wal` files of the same canonical project (worktree, detached,
  commit, range, merge-base, and earlier branch-only filenames). It never
  imports rows, never touches other projects' files or unknown files, and never
  touches review.nvim data. Failures are reported and never described as a
  successful migration.
- Keep DuckDB calls short-lived: one CLI subprocess with a bounded timeout, no
  persistent connection or FFI binding; retry only on lock contention. Make write
  success observable before announcing a saved note.

## Domain model

`Note = {id, author, text, target}`. A target is `file(path)`,
`line(path, side, n)`, or `range(path, side, first, last)`; `side` is `left` or
`right`. A file note has no side or line. Normalize reversed selections once and
never combine "no line" with a magic line number. Notes may additionally carry
informational origin metadata (`origin_branch`, `origin_commit_oid`,
`origin_commit_sha`): it is written once at creation, preserved by edit and
resolve, and never determines the DB filename, cache key, read predicate, or
visibility. Every branch, commit, review tab, home browser, and dock in a
project sees the same project note set.

## Commands

`:HunkNotes open` / `add` / `file` / `diagnostics` / `export` / `close` /
`clear`, plus `commit`, `range`, and `merge-base`.

[DiffBandit]: https://github.com/tkolleh/diffbandit.nvim
