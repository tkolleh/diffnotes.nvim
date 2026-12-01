# diffnotes.nvim

File, line, and range notes for [DiffBandit](https://github.com/tkolleh/diffbandit.nvim) in Neovim.

> **Status: initial scaffold.** This repository currently contains only project
> documentation and a license. No plugin code has been published yet; the
> capabilities below are the target, not something you can install today.

## What it will do

diffnotes.nvim annotates a DiffBandit diff with persistent notes, then lets you
find and export them:

- **File, line, and range notes** anchored to the left (source) or right
  (destination) pane of a diff.
- **Persistence** scoped to a branch or revision range, stored independently of
  any other plugin.
- **List and jump** to a saved note, landing on the same file, pane, and line.
- **Markdown export** for sharing or pasting into a review.

DiffBandit is the diff engine: it owns files, buffers, editing, and navigation.
diffnotes.nvim owns notes — their presentation, persistence, and export — and
does not re-implement diffing.

## Planned first milestone

In a real working-tree diff: write a note on the left side, quit Neovim, reopen,
choose the note from a list, land on the same file, pane, and line, and export
the note as Markdown. The right working-tree file remains editable throughout.

## Requirements (planned)

- Neovim 0.11+
- Git
- [`duckdb`](https://duckdb.org) CLI on `PATH`
- [diffbandit.nvim](https://github.com/tkolleh/diffbandit.nvim)

## Installation

Not yet available. Installation instructions will ship with the first release.

## License

[Apache-2.0](LICENSE). Copyright 2026 tkolleh.
