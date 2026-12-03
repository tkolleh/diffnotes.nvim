# diffnotes.nvim

File, line, and range notes for [DiffBandit](https://github.com/tkolleh/diffbandit.nvim) in Neovim.

> **Status: in progress.** The working-tree milestone and commit/range/merge-base
> reviews are implemented and tested. Release packaging is in progress.

## What it does

diffnotes.nvim annotates a DiffBandit diff with file, line, and range notes,
then lets you find and export them:

- **File, line, and range notes** anchored to the left (source) or right
  (destination) pane of a diff.
- **Persistence** scoped to the project, branch or revision mode, and full
  resolved Git object IDs, stored in DuckDB independently of any other plugin.
- **List and jump** to a saved note, landing on the same file, pane, and line.
- **Markdown export** for sharing or pasting into a review.

DiffBandit is the diff engine: it owns files, buffers, editing, and navigation.
diffnotes.nvim owns notes — their presentation, persistence, and export — and
does not re-implement diffing.

## Implemented so far

- Note model, target resolution, and deterministic Markdown export (pure, tested).
- A DiffBandit adapter and worktree attachment: `:DiffNotes open`, then
  `:DiffNotes add`, `:'<,'>DiffNotes add`, or `:DiffNotes file` to write notes.
- Notes render as extmarks on the correct pane, independently left and right,
  and detach cleanly on close, file switch, or tab switch.
- Durable DuckDB persistence scoped to the branch and resolved HEAD commit,
  with `:DiffNotes clear` as the only explicit reset. Notes and their scope
  survive review close and same-commit reopen.
- `:DiffNotes list` to pick a note and jump to it, and `:DiffNotes export` to
  copy the review as Markdown.
- `:DiffNotes diagnostics` for a read-only DuckDB executable and query health check.
- `:DiffNotes commit|range|merge-base` for single-commit, direct-range, and
  fork-point reviews. Revision scopes are pinned to resolved commits, so a
  review is a stable snapshot of a specific comparison.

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

Notes are stored under `stdpath("data")/diffnotes/`, keyed by project and scope.
Canonical scope keys use full resolved Git object IDs; short SHAs are display
metadata only. This pre-release identity change leaves older branch-only and
short-SHA-keyed databases untouched, but they are not imported, migrated, or
shown by the new scope keys. Back up or export those files separately if needed.
diffnotes uses distinct commands, help tags, and data paths from review.nvim, so
the two plugins can coexist.

## License

[Apache-2.0](LICENSE). Copyright 2026 tkolleh.
