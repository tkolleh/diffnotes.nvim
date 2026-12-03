# diffnotes Notes Browser — Implementation Plan

Status: maintainer requirements confirmed; Phase 0 code review completed · 2026-12-02
Branch: `feat/align-diffbandit-events`
Design artifacts: `.archify/architecture-notes-browser-20261202-130139/`, `.archify/workflow-note-add-20261202-130139/`
Authoritative upstream plan: `docs/research/diffnotes-project-plan.md` in the review.nvim worktree (§8)

---

## 1. Goal

Replace diffnotes' prompt-based UX (`vim.ui.select` list, `vim.ui.input` add) with a
DiffBanditGitLog-style **notes browser**: a read-only list pane plus a modifiable
compose/edit pane, usable standalone or docked under an open review, with notes that
**outlive the review session** because they are keyed by scope (branch + commit sha).

The browser architecture is ported from the engine's `util/log_view.lua` after a deep
review of `:DiffBanditGitLog`. Key portable techniques: one list buffer shown in many
windows (home + per-tab docks), positional row→data mapping (row N+1 = note N), plain
text rendering with extmark column highlights, split-with-`enter=false` detail panes,
idle-debounced follow, `BufWipeout`-once disposal, and live keyhelp.

## 2. Confirmed requirements

1. **Scope-keyed lifecycle first.** Notes and the browser key off commit sha + branch name;
   both outlive a closed review. Revision scopes stay pinned to resolved commits.
   Canonical keys use full resolved Git object IDs; `commit_sha`/`short_sha`
   retain the short display form. Worktrees combine project + encoded branch +
   full HEAD, while detached worktrees remain distinct from commit reviews.
   Range and merge-base rows display the resolved tip short SHA. The pre-release
   identity change leaves branch-only and short-SHA-keyed databases untouched,
   but does not import, migrate, or expose them under the new keys.
2. **Per-scope DB files** under `stdpath("data")/diffnotes/` (revised from an earlier
   single-DB-per-installation requirement after the 2026-12-02 storage investigation:
   browser reads are cache-served either way, and one global file would add row-based
   clear, global lock contention, an import migration, and an all-or-nothing schema guard
   for no read benefit). The DB never lives in the plugin installation directory — plugin
   managers can wipe it on update.
3. **Ordering.** List ordered by created/last-modified timestamps, most recent first:
   `ORDER BY COALESCE(modified_at, created_at) DESC, id ASC` — the `id` tiebreak is
   mandatory (`os.time()` second granularity ties constantly). The cache re-sorts on
   mutation; resolved state never changes membership or ordering.
4. **Row format.** One line per note: line number, scope short sha, then the comment,
   truncated for visibility. Target form:
   `41 (3fe8d1w): This is a very long example comment that is cut off for visibility...`
   - File notes render `-` instead of a line number; ranges render `first-last`.
   - The sha is captured once in the **scope metadata**, never inferred from the note
     target or re-resolved during rendering. Worktree scope resolution captures
     `git rev-parse --short HEAD`; a single-commit scope uses its resolved commit and
     range/merge-base scopes use the resolved tip. Keep the existing short-id contract
     used by `scope.resolve_ref` and the generated scope specs.
   - Truncation ports the engine's display-width-aware `ui.truncate_dotted` behavior
     into diffnotes. Do not import engine-internal utility modules across the adapter
     seam.
5. **Resolved state.** Notes gain a `resolved` flag; resolved notes render with
   strikethrough (extmark highlight group with `strikethrough = true`; Neovim ≥ 0.10).
   `<Space>` toggles resolution in the list; resolved notes do **not** sink.
6. **Anchors are targets, not shas.** A note's anchor is `file(path)` |
   `line(path, side, n)` | `range(path, side, first, last)` — no hunk identity is stored.
   A true per-hunk identifier needs new DiffBandit engine surface; out of scope.
7. **Browser shape.**
   - Two splits: **read-only list pane** + **modifiable compose/edit pane**.
   - Row 1 is a header, so displayed row N+1 selects `ordered_notes[N]`; an empty-list
     placeholder has no note mapping. Derive this lookup from the ordered projection
     rather than maintaining a second mutable row map that can drift.
   - `i` in the list moves focus to the compose split; if the cursor is on an existing
     note, the new note reuses that note's target, otherwise it uses the diff cursor.
   - `e` edits the selected note (compose pane loads its body), `d` deletes with confirm.
   - `<CR>` jumps the diff to the note; `q` cascade-closes; `p` toggles detail; `R` reloads;
     `g?` shows live keyhelp. DiffBandit-style single keys, buffer-local.
   - Home window + optional dock under an open review; the home window closes when a
     review opens from it (the dock becomes the browser).
   - Debounced follow (150 ms) jumps the diff as the list cursor moves — **config-gated**,
     and only in a dock whose list window is current.
   - `CursorMoved` never queries DuckDB — it only arms the debounce.
8. **Command surface.** In Stage 6, bare `:DiffNotes` opens the browser (list + browse +
   edit in one place) and the `list` subcommand is removed. `add`/`file` remain for
   pane-anchored quick adds from the diff. Stage 0 adds only `:DiffNotes diagnostics`;
   until Stage 6, bare `:DiffNotes` still opens a worktree review and `list` remains.

## 3. Storage decisions (2026-12-02 investigations)

### 3.1 Schema v2 (per-scope files, in-place migration)

Schema v1 already persists `created_at INTEGER NOT NULL`; only the in-memory constructors
leave it to the caller. Do not add a second creation-time column. Schema v2 adds:

```sql
BEGIN TRANSACTION;
ALTER TABLE notes ADD COLUMN modified_at BIGINT;               -- NULL until first edit/resolve
ALTER TABLE notes ADD COLUMN resolved BOOLEAN NOT NULL DEFAULT FALSE;
INSERT INTO meta (key, value) VALUES ('schema_version', '2')
  ON CONFLICT (key) DO UPDATE SET value = excluded.value;
COMMIT;
-- keep PRIMARY KEY (id); optionally:
CREATE INDEX IF NOT EXISTS idx_notes_created ON notes (created_at DESC);
```

- A fresh database receives the complete v2 schema directly. For an existing database,
  read `meta.schema_version` before **any** write: version `"1"` runs the transaction
  above, version `"2"` needs no `ALTER`, and a newer/unknown/malformed version returns an
  error without modifying the file. The gate is a client-selected SQL script, not an
  unconditional `CREATE TABLE IF NOT EXISTS` plus `ALTER` sequence.
- The version stamp must use `DO UPDATE SET value = excluded.value`; today's `DO NOTHING`
  would leave a migrated database stamped `"1"` and re-run the `ALTER` on the next open.
  A failed migration is not memoized as healthy and must never trigger a reset.
- Add `store.update` / `store.delete` / `store.resolve`. After the DB write succeeds,
  commit a new cached note/list value and re-sort most-recent-first. The private cache may
  use mutation internally, but do not mutate caller-owned notes or expose a write-through
  table; failed durable writes leave visible state unchanged.
- Assign `created_at`/`modified_at` before the corresponding durable write so the cached
  and persisted values cannot diverge. Decode SQL NULL→nil for `modified_at`; JSON
  booleans decode to Lua booleans. Include the new columns in every v2 insert/select and
  preserve the target mapping: file=`path`; line=`side,start_line`→`side,line`;
  range=`side,start_line,end_line`→`side,first,last`.

### 3.2 DB transport — decided changes (win ÷ risk order)

Measured: one duckdb op ≈ 29 ms (≈27 ms CLI startup; spawn 1.4 ms); `vim.json.decode`
≈ 0.28 ms / 64 KB (~1% of an op); today's `insert`/`select_all` ≈ 95 ms because
`ensure_schema` adds a meta-check SELECT spawn + schema exec spawn before the statement.

1. **Memoize `ensure_schema`** per DB path — every steady-state op drops from 3 spawns
   (~95 ms) to 1 (~30 ms). Cache only successful schema creation/validation, retry after
   errors, invalidate on `clear` (including an already-absent file), and re-check file
   existence on a memo hit so external deletion followed by recreation bootstraps safely.
2. **`-readonly` on SELECTs** — shared lock so concurrent nvim instances can read. Pass it
   only once the DB file is known to exist (the existing-file meta check and post-ensure
   `select_all`); `-readonly` errors on a missing file. Writes never use it.
3. **Keep `-json` + spawn-per-op.** No persistent process, no CSV/list row protocol.
4. **Pin DuckDB v2.0.1 in both CI jobs** (replace `releases/latest`) + one output-shape
   stability test covering row keys, text/newlines, integers, booleans, and NULL.
5. **Stage 0 diagnostics:** `:DiffNotes diagnostics` runs `duckdb --version` and a trivial
   in-memory `SELECT 1`, returns actionable errors, and never resolves a scope or touches
   a DiffNotes DB. This is decided, not optional.

### 3.3 Rejected options (evidence recorded; re-raise only with new requirements)

- **Persistent async DB process.** Saves ~25–32 ms per user action — imperceptible at
  load-per-session / mutation-per-action frequency. A permanently-attached RW process takes
  the exclusive lock at startup and blocks all other processes (even readers); `clear`
  while attached orphans data into a deleted inode (data lost at exit). The only lock-safe
  variant is an in-memory CLI with per-request `ATTACH`/`DETACH` and a JSON ack protocol
  (framing: statements end with `;`, trailing `SELECT 1 AS __dn_ack`, stderr-window error
  detection, ATTACH-leak cleanup). Documented here; do not build.
- **Drop JSON for CSV/list rows.** A correct RFC 4180 parser is 7× slower than
  `vim.json.decode` (1.97 ms vs 0.28 ms) on 40% less data; both formats are corruptible by
  note text (raw newlines, unescaped separators), untyped, and have no safe multi-statement
  framing. Negative win.
- **"Spawn on any diffbandit command".** Unsatisfiable without engine cooperation:
  `:DiffBanditGitLog` emits no event diffnotes can hook. Lazy spawn on first DB use is
  equivalent in cost anyway (DB ops only happen on user actions).

## 4. Implementation sequence

Each stage is reviewable and keeps CI green.

| Stage | Work | Evidence to pass |
|---|---|---|
| 0 | Transport: memoize `ensure_schema` (invalidate on clear), `-readonly` SELECTs, pin DuckDB v2.0.1 in CI + output-shape test, read-only diagnostics | Unit suite green; memo error/clear/recreate specs; diagnostics and legacy command-routing specs; CI green on pinned DuckDB |
| 1 | Scope-keyed lifecycle: browser/attachment state keyed by scope (branch + commit sha); expose captured scope metadata; survive review close | Generated scope metadata spec + new spec: reopen review after close → same scope resolved, notes still listed |
| 2 | Storage v2: `modified_at`, `resolved`, gated in-place `ALTER TABLE`, `store.update/delete/resolve`, recency sort with `id` tiebreak; failed clear/mutations preserve visible state | Round-trip specs for new columns; migration spec (v1 file → v2 in place); cache re-sort and failure-preservation specs |
| 3 | `browser.lua`: list buffer + compose buffer, positional row→note map, row format `41 (3fe8d1w): …`, ordering, strikethrough for resolved, `BufWipeout` disposal, live keyhelp | Unit specs: render rows, truncation, strikethrough hl, disposal; live spec: open browser in a review |
| 4 | Compose flows: `i` (anchor to cursor note or diff cursor), `e` edit, `d` delete, `<CR>` jump | Live specs: add via `i` with and without cursor note; edit persists; delete removes; jump lands |
| 5 | Dock mode + follow: dock per review tab, home window closes when review opens from it, 150 ms debounced config-gated follow | Live spec: docked browser follows cursor with debounce; follow disabled by config |
| 6 | Command surface: bare `:DiffNotes` opens browser, remove `list`, keep `add`/`file` | Command specs updated; docs/help tags updated |

## 5. Modules

- **New** `lua/diffnotes/browser.lua` — port (not import) the `util/log_view.lua` patterns:
  state (`ordered_notes`, docks, generation, `rendered_width`, `disposed`), render (full
  re-render, extmark columns, modifiable-toggling), window/buffer management
  (`bufhidden=hide`, `nvim_open_win` splits, `enter=false`), follow, disposal. Positional
  selection derives from `ordered_notes`; log_view's read-only detail pane is not a compose
  implementation.
- **New** `lua/diffnotes/compose.lua` — the modifiable pane: Insert-mode scratch buffer,
  draft state, save through `notes.add`/`notes.update`, cancel restores. Keyhelp, dotted
  truncation, and debounce behavior are diffnotes-local equivalents of the engine patterns;
  `diffnotes.diff` remains the only module that requires DiffBandit.
- **Modified**: `plugin/diffnotes.lua` (bare `:DiffNotes` → browser; drop `list`),
  `commands.lua` (browser entry points), `config.lua` (`browser` section: dock, follow,
  `follow_debounce_ms`, keys, width), `hooks.lua` (browser open/revalidate/detach),
  `store.lua` (update/delete/resolve + recency sort), `storage.lua` (schema v2, migration,
  memoized ensure, `-readonly` reads), `duckdb.lua` (readonly flag, Stage 0 diagnostics),
  `scope.lua` (captured commit/branch metadata), `session.lua` (scope-keyed registry).
- **Tests**: new `tests/browser_spec.lua`, `tests/compose_spec.lua`; updates to
  `storage_spec.lua`, `store_spec.lua`, `duckdb_spec.lua`, `commands`/`hooks` specs.
  Generated specs activate by stage according to `docs/generated-test-stages.md`; later-
  stage files stay under ignored `tests-future/` until their owner activates them.

## 6. Risks to engineer against

1. **Event loops**: browser re-render → jump → `FileChanged` → re-render. Mitigate with the
   debounce + "already at this note" early-exit + a `suppress_follow` flag for
   programmatic cursor moves.
2. **DuckDB discipline**: only session-open load, `R`, and mutations may touch the CLI;
   `CursorMoved`/`BufEnter` may not. Async writes are generation-guarded; visible cache
   values are replaced only after the write succeeds.
3. **Buffer identity**: `:bwipeout` of the list buffer while a dock is open — the
   `BufWipeout`-once path closes panes and flips `disposed`; late callbacks re-check it.
4. **Keymaps**: browser buffers get their own buffer-local maps + augroup cleanup; the
   pane-buffer displaced-map machinery in `keymaps.lua` stays untouched.
5. **Engine window churn**: the engine reshapes the tab on panel toggles/file switches;
   re-validate docks (a `shows()`-style predicate) and re-dock if the anchor died.
6. **Focus fights**: `notes.jump` moves the diff cursor; decide explicitly whether the list
   cursor stays or follows (engine's `sync_cursor` does the reverse deliberately).
7. **Multi-note locations and stale lines**: several notes can share a target; the detail
   pane shows siblings; jumping to a stale line surfaces the existing stale-location error.
8. **Full re-render discipline**: re-render only on mutation/width change, never on
   `CursorMoved`; keep rows cheap (one line each, truncated).
9. **Memoization boundary**: the schema memo is per process and per path. Cooperative
   `storage.clear` and external file deletion are handled; an out-of-band writer that
   changes the schema version in an existing file is not re-queried on every operation.
   The unsupported-version spec must simulate a fresh process/invalidation explicitly.
10. **Existing clear failure**: `store.clear_scope` currently drops its cache before
    `storage.clear` reports success. Stage 2 must reverse that visible-state ordering so a
    failed delete preserves the notes, without broadening Stage 0 transport work.
11. **Engine-version evidence**: CI still checks out `d760271`, while this plan's event
    contract is `4523098`; the local checkout is the descendant `3ee98b8`. Do not silently
    treat local live success as CI engine parity. Final integration must select and pin a
    compatible engine SHA, rerun live suites against that exact revision, and record it.

## 7. Decided micro-decisions (Phase 0)

- **Resolved toggle: `<Space>`.** It is buffer-local to diffnotes' read-only list. The
  engine uses `<Space>` for staging/toggling in panel, folder, and action buffers, not in
  `log_view`'s list, so those mappings do not collide. Live keyhelp must reflect remaps or
  disabling rather than hard-coding this default.
- **Resolved notes do not sink.** Recency (`modified_at ?? created_at` descending, `id`
  ascending) is the only order. This matches the Allium `RecencyThenStableId` invariant
  and generated ordering/resolve assertions.
- **Diagnostics ships in Stage 0.** It is a scope-independent, read-only executable/query
  health check. It does not open a browser, repair storage, or alter the legacy bare/list
  command behavior before Stage 6.

## 8. Phase 0 verification record

- **Storage/migration:** `storage.lua` at the reviewed base has v1 `created_at INTEGER NOT
  NULL`, the three tagged target row shapes above, and `ON CONFLICT DO NOTHING`. A scratch
  DuckDB v2.0.1 probe created a real v1 file, ran the transaction in §3.1, and read back
  `modified_at = NULL`, `resolved = false`, and `schema_version = "2"`; `-readonly` then
  queried the existing file successfully. The no-file `-readonly` restriction remains why
  `ensure_schema` precedes scoped SELECTs.
- **Rows/scopes:** `model.lua` uses `line` and `first`/`last`, not the SQL `start_line`/
  `end_line` names. `scope.lua` currently returns only `key` and `label`; revision helpers
  resolve short ids but do not expose them as fields. Stage 1 must therefore add metadata,
  not merely read an already-present `short_sha`. Capture it at scope resolution rather
  than spawning Git from row rendering.
- **Browser evidence:** pinned engine `4523098:lua/diffbandit/util/log_view.lua` confirms
  one header row (`commits[N]` at N+1), `bufhidden=hide`, non-entering split windows,
  `shows()` validation, scheduled unused-buffer disposal, once-only `BufWipeout`, live
  keyhelp, and 150 ms idle follow. Its detail buffer is read-only, so compose needs a new
  lifecycle rather than a renamed detail pane.
- **Engine premise correction:** local `3ee98b8` is a verified descendant of `4523098`.
  `log_view.lua`, `keyhelp.lua`, `ui.lua`, and `config.lua` are unchanged between them;
  `events.lua` and `session/init.lua` have later changes. Pattern review used the required
  pinned revision; later live runs use the local descendant and are labeled accordingly.
- **CI premises:** both DuckDB install steps used `releases/latest` before Stage 0. Neither
  contained the suspected `github.com//duckdb` double slash. The integration engine ref was
  (and in Stage 0 remains) `d760271`; changing that is deferred to the compatible-engine
  integration work, not hidden inside the DuckDB pin.
- **Design-artifact wording:** where the Archify cards say “line/hunk” or “resolve scope”,
  this plan's reviewed target-only anchor and note-resolution semantics take precedence.
  Visible refresh follows durable success; the workflow card's “cache + DuckDB” wording is
  not permission to update the cache first.
- **Generated coverage:** 147/147 obligation markers are preserved and staged according to
  `docs/generated-test-stages.md`. No generated Stage 2 storage-migration spec exists, so
  that stage must add real migration and mutation tests rather than claiming coverage from
  the marker total.
