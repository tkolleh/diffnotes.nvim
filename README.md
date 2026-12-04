# diffnotes.nvim

File, line, and range notes for [DiffBandit](https://github.com/tkolleh/diffbandit.nvim) in Neovim.

> **Status: in progress.** The working-tree milestone and commit/range/merge-base
> reviews are implemented and tested. Storage is migrating from per-scope
> databases to one project-shared database (schema v3); release packaging is in
> progress.

## What it does

diffnotes.nvim annotates a DiffBandit diff with file, line, and range notes,
then lets you find and export them:

- **File, line, and range notes** anchored to the left (source) or right
  (destination) pane of a diff.
- **Persistence** in one DuckDB database per Git project
  (`stdpath("data")/diffnotes/<project_id>.db`, schema v3), independent of any
  other plugin. Branch and commit identity remain on notes only as informational
  origin metadata.
- **Browse, edit, resolve, and jump** from a notes browser, landing on the same
  file, pane, and line.
- **Markdown export** for sharing or pasting into a review.

DiffBandit is the diff engine: it owns files, buffers, editing, and navigation.
diffnotes.nvim owns notes — their presentation, persistence, and export — and
does not re-implement diffing.

## Implemented so far

- Note model, target resolution, and deterministic Markdown export (pure, tested).
- Bare `:DiffNotes` opens or focuses the project's notes browser. Outside a
  review it opens a standalone home browser; inside a review it creates or
  focuses that tab's dock. `:DiffNotes open` explicitly opens a worktree review
  and preserves the home-to-dock handoff.
- `:DiffNotes add`, `:'<,'>DiffNotes add`, and `:DiffNotes file` remain quick-add
  commands for pane-anchored notes.
- Notes render as extmarks on the correct pane, independently left and right,
  and detach cleanly on close, file switch, or tab switch.
- Durable DuckDB persistence in one `<project_id>.db` per Git project: every
  branch, commit, review mode, review tab, and restart sees the same note set.
  `:DiffNotes clear` is the only explicit reset and is project-wide (after
  confirmation). Notes survive review close and reopen.
- `:DiffNotes export` copies the review as Markdown.
- `:DiffNotes diagnostics` for a read-only DuckDB executable and query health check.
- `:DiffNotes commit|range|merge-base` for single-commit, direct-range, and
  fork-point reviews. Revision scopes are pinned to resolved commits, so a
  review is a stable snapshot of a specific comparison.

## Notes browser

The list has buffer-local normal-mode mappings: `i` add, `e` edit, `d` delete
with confirmation, `<CR>` jump, `<Space>` toggle resolved, `p` toggle
same-target detail, `R` reload, `q` close the browser, and `g?` show live help.
Compose starts in Insert mode; `:w` saves through `BufWriteCmd`, and normal-mode
`<Esc>` cancels without writing. Empty saves leave the draft open.

Each row shows the note's line/range and its **origin short sha** — the
branch/commit the note was captured in, stored on the note itself. Notes added
from the home browser capture the project's current worktree origin; a note
created without a resolvable origin renders `?` in the sha position.

Docking and cursor-follow are enabled by default. Follow waits 150 ms, runs only
in the actual focused dock list, and never reads DuckDB on cursor movement:

```lua
require("diffnotes").setup({
  browser = {
    dock = true,
    follow = true,
    follow_debounce_ms = 150,
  },
})
```

## Requirements

- Neovim 0.11+
- Git
- [`duckdb`](https://duckdb.org) CLI on `PATH`
- [diffbandit.nvim](https://github.com/tkolleh/diffbandit.nvim)

## Installation

Requires DiffBandit and the `duckdb` CLI on `PATH`. With lazy.nvim:

```lua
{
  "tkolleh/diffnotes.nvim",
  dependencies = { "tkolleh/diffbandit.nvim" },
  config = function()
    require("diffnotes").setup({})
  end,
}
```

Notes are stored under `stdpath("data")/diffnotes/` in one `<project_id>.db`
(schema v3) per Git project, where `project_id` hashes the canonical project
root (path aliases such as `/var` vs `/private/var` are canonicalized, and
worktrees of one repository share one project database). Notes optionally carry
informational origin metadata (`branch_name`, `commit_oid`, `commit_sha`) that
never determines which notes are shown. `:DiffNotes clear` deletes **all** notes
of the project across branches and commits after confirmation. On first v3
initialization, a user-authorized one-time cleanup may delete recognized legacy
per-scope DiffNotes `.db`/`.db.wal` files of the same project **without
importing rows**; it never touches other projects' files, unknown files, or
review.nvim data. diffnotes uses distinct commands, help tags, and data paths
from review.nvim, so the two plugins can coexist.

## License

[Apache-2.0](LICENSE). Copyright 2026 tkolleh.
