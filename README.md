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
- **Browse, edit, resolve, and jump** from a notes browser, landing on the same
  file, pane, and line.
- **Markdown export** for sharing or pasting into a review.

DiffBandit is the diff engine: it owns files, buffers, editing, and navigation.
diffnotes.nvim owns notes — their presentation, persistence, and export — and
does not re-implement diffing.

## Implemented so far

- Note model, target resolution, and deterministic Markdown export (pure, tested).
- Bare `:DiffNotes` opens or focuses the scope's notes browser. Outside a review
  it opens a standalone home browser; inside a review it creates or focuses that
  tab's dock. `:DiffNotes open` explicitly opens a worktree review and preserves
  the home-to-dock handoff.
- `:DiffNotes add`, `:'<,'>DiffNotes add`, and `:DiffNotes file` remain quick-add
  commands for pane-anchored notes.
- Notes render as extmarks on the correct pane, independently left and right,
  and detach cleanly on close, file switch, or tab switch.
- Durable DuckDB persistence scoped to the branch and resolved HEAD commit,
  with `:DiffNotes clear` as the only explicit reset. Notes and their scope
  survive review close and same-commit reopen.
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

Notes are stored under `stdpath("data")/diffnotes/`, keyed by project and scope.
Canonical scope keys use full resolved Git object IDs; short SHAs are display
metadata only. This pre-release identity change leaves older branch-only and
short-SHA-keyed databases untouched, but they are not imported, migrated, or
shown by the new scope keys. Back up or export those files separately if needed.
diffnotes uses distinct commands, help tags, and data paths from review.nvim, so
the two plugins can coexist.

## License

[Apache-2.0](LICENSE). Copyright 2026 tkolleh.
