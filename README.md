# diffnotes.nvim

File, line, and range notes for [DiffBandit](https://github.com/tkolleh/diffbandit.nvim) in Neovim.

> **Status: in progress.** Working-tree notes against a real DiffBandit session
> are implemented and tested. Durable DuckDB persistence and list/jump/export
> are still to come.

## What it does

diffnotes.nvim annotates a DiffBandit diff with file, line, and range notes,
then lets you find and export them:

- **File, line, and range notes** anchored to the left (source) or right
  (destination) pane of a diff.
- **Persistence** scoped to a branch or revision range, stored in DuckDB,
  independently of any other plugin.
- **List and jump** to a saved note, landing on the same file, pane, and line
  (planned).
- **Markdown export** for sharing or pasting into a review (pure renderer done;
  command surface planned).

DiffBandit is the diff engine: it owns files, buffers, editing, and navigation.
diffnotes.nvim owns notes — their presentation, persistence, and export — and
does not re-implement diffing.

## Implemented so far

- Note model, target resolution, and deterministic Markdown export (pure, tested).
- A DiffBandit adapter and worktree attachment: `:DiffNotes open`, then
  `:DiffNotes add`, `:'<,'>DiffNotes add`, or `:DiffNotes file` to write notes.
- Notes render as extmarks on the correct pane, independently left and right,
  and detach cleanly on close, file switch, or tab switch.
- Durable DuckDB persistence scoped to the branch, with `:DiffNotes clear` as
  the only explicit reset.

## Requirements

- Neovim 0.11+
- Git
- [`duckdb`](https://duckdb.org) CLI on `PATH`
- [diffbandit.nvim](https://github.com/tkolleh/diffbandit.nvim)

## Installation

Not yet available. Installation instructions will ship with the first release.

## License

[Apache-2.0](LICENSE). Copyright 2026 tkolleh.
