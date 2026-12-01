# diffnotes.nvim

File, line, and range notes for [DiffBandit](https://github.com/tkolleh/diffbandit.nvim) in Neovim.

> **Status: in progress.** The working-tree milestone is implemented and tested:
> write a note, quit, reopen, list, jump to it, and export it as Markdown.
> Commit/range/merge-base reviews and release packaging are still to come.

## What it does

diffnotes.nvim annotates a DiffBandit diff with file, line, and range notes,
then lets you find and export them:

- **File, line, and range notes** anchored to the left (source) or right
  (destination) pane of a diff.
- **Persistence** scoped to a branch or revision range, stored in DuckDB,
  independently of any other plugin.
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
- Durable DuckDB persistence scoped to the branch, with `:DiffNotes clear` as
  the only explicit reset.
- `:DiffNotes list` to pick a note and jump to it, and `:DiffNotes export` to
  copy the review as Markdown.

## Requirements

- Neovim 0.11+
- Git
- [`duckdb`](https://duckdb.org) CLI on `PATH`
- [diffbandit.nvim](https://github.com/tkolleh/diffbandit.nvim)

## Installation

Not yet available. Installation instructions will ship with the first release.

## License

[Apache-2.0](LICENSE). Copyright 2026 tkolleh.
