# diffnotes Notes Browser — Implementation Plan (project-shared revision)

Status: project-shared migration requirements confirmed; docs-first stage complete · 2026-12-03
Branch: `feat/align-diffbandit-events`
Design artifacts: `.archify/architecture-notes-browser-20261202-130139/`, `.archify/workflow-note-add-20261202-130139/`
Authoritative upstream plan: `docs/research/diffnotes-project-plan.md` in the review.nvim worktree (§8)
Gap ledger: `docs/project-shared-database-gap-ledger.md`
Data-shape map: `docs/project-shared-database-schema.xmind`

---

## 1. Goal

DiffNotes keeps its notes browser — a read-only list pane plus a modifiable
compose/edit pane, usable standalone or docked under an open review — but
**notes are keyed by Git project, not by review scope**: one database per
project (`<project_id>.db`), so notes **survive across branches, commits,
review modes, review tabs, restarts, and review close**. Every branch, commit,
review tab, home browser, and dock in a project sees the same note set.
Branch and commit metadata remain on individual notes only as **informational
origin metadata**; they never determine the database filename, cache key, read
predicate, or visibility.

The browser architecture is ported from the engine's `util/log_view.lua` after
a deep review of `:DiffBanditGitLog`. Key portable techniques: one list buffer
shown in many windows (home + per-tab docks), positional row→data mapping (row
N+1 = note N), plain text rendering with extmark column highlights,
split-with-`enter=false` detail panes, idle-debounced follow,
`BufWipeout`-once disposal, and live keyhelp.

## 2. Confirmed requirements

1. **Project-shared storage.** One DuckDB database per Git project:
   `stdpath("data")/diffnotes/<project_id>.db`. `project_id` is a stable,
   filename-safe 12-hex hash of the canonical project identity. Branch and
   commit identity never appear in a filename, cache key, or read predicate.
   The DB never lives in the plugin installation directory — plugin managers
   can wipe it on update.
2. **Project-shared visibility.** Every branch, commit, review mode, review
   tab, home browser, and dock in a project reads the same note set, ordered
   by recency. Review tabs retain only their current review origin for
   note-creation capture, never for visibility.
3. **One project cache and one project browser runtime.** `store.lua` caches
   one note list per canonical project; `browser.lua` keeps one browser
   runtime/projection per project shared by the home window and all docks.
   A note from any origin appears in every project view.
4. **Informational origin metadata.** Notes optionally carry
   `branch_name`, `commit_oid`, and `commit_sha` — captured once at creation
   from the composing context: the review origin when created in a review, or
   the project's current worktree origin for home-browser adds (re-resolved
   at save time). Edit and resolve preserve origin. Origin never filters
   reads or determines visibility.
5. **Schema v3.** Fresh project databases are created directly as v3 (see §3.1).
   No in-place upgrade of legacy scoped files exists: they are deleted by the
   one-time cleanup (§3.4), never imported.
6. **Ordering.** List ordered by created/last-modified timestamps, most recent
   first: `ORDER BY COALESCE(modified_at, created_at) DESC, id ASC` — the `id`
   tiebreak is mandatory (`os.time()` second granularity ties constantly). The
   cache re-sorts on mutation; resolved state never changes membership or
   ordering.
7. **Row format.** One line per note: line number, the note's own origin short
   sha, then the comment, truncated for visibility. Target form:
   `41 (3fe8d1w): This is a very long example comment that is cut off for visibility...`
   - File notes render `-` instead of a line number; ranges render `first-last`.
   - The sha is the note's persisted `origin_commit_sha`, never the viewer's
     current review and never re-resolved during rendering. When the note has
     no origin sha, the row renders the literal `?` in the sha position.
   - Truncation ports the engine's display-width-aware `ui.truncate_dotted`
     behavior into diffnotes. Do not import engine-internal utility modules
     across the adapter seam.
8. **Resolved state.** Notes gain a `resolved` flag; resolved notes render with
   strikethrough (extmark highlight group with `strikethrough = true`; Neovim ≥
   0.10). `<Space>` toggles resolution in the list; resolved notes do **not**
   sink.
9. **Anchors are targets, not shas.** A note's anchor is `file(path)` |
   `line(path, side, n)` | `range(path, side, first, last)` — no hunk identity
   is stored. A true per-hunk identifier needs new DiffBandit engine surface;
   out of scope.
10. **Browser shape.**
    - Two splits: **read-only list pane** + **modifiable compose/edit pane**.
    - Row 1 is a header, so displayed row N+1 selects `ordered_notes[N]`; an
      empty-list placeholder has no note mapping. Derive this lookup from the
      ordered projection rather than maintaining a second mutable row map that
      can drift.
    - `i` in the list moves focus to the compose split; if the cursor is on an
      existing note, the new note reuses that note's target, otherwise it uses
      the diff cursor.
    - `e` edits the selected note (compose pane loads its body), `d` deletes
      with confirm.
    - `<CR>` jumps the diff to the note; `q` cascade-closes; `p` toggles detail;
      `R` reloads; `g?` shows live keyhelp. DiffBandit-style single keys,
      buffer-local.
    - Home window + optional dock under an open review; the home window closes
      when a review opens from it (the dock becomes the browser).
    - Debounced follow (150 ms) jumps the diff as the list cursor moves —
      **config-gated**, and only in a dock whose list window is current.
    - `CursorMoved` never queries DuckDB — it only arms the debounce.
11. **Command surface.** Bare `:DiffNotes` opens the browser (list + browse +
    edit in one place) and the `list` subcommand is removed. `add`/`file` remain
    for pane-anchored quick adds from the diff. `:DiffNotes diagnostics` is the
    read-only health check.
12. **Project-wide confirmed clear.** `:DiffNotes clear` deletes **all** notes
    of the project across every branch and commit, after confirmation. Visible
    notes change only after the durable reset succeeds; failure preserves the
    database and the visible notes. Other projects remain byte-for-byte
    unchanged.
13. **One-time legacy cleanup.** A narrowly specified, user-authorized, one-time
    v3 initialization cleanup for the current project deletes recognized legacy
    scoped DiffNotes `.db`/`.db.wal` files without importing rows (§3.4).

## 3. Storage decisions

### 3.1 Schema v3 (one project DB, no migration of scoped files)

Fresh project databases are created directly as v3. There is no v1/v2 upgrade
path: legacy scoped files are deleted by the one-time cleanup, never migrated.

```sql
CREATE TABLE notes (
  id TEXT PRIMARY KEY,
  author TEXT NOT NULL,
  text TEXT NOT NULL,
  target_kind TEXT NOT NULL,
  path TEXT NOT NULL,
  side TEXT,
  start_line INTEGER,
  end_line INTEGER,
  created_at BIGINT NOT NULL,
  modified_at BIGINT,
  resolved BOOLEAN NOT NULL DEFAULT FALSE,
  branch_name TEXT,
  commit_oid TEXT,
  commit_sha TEXT,
  CHECK (
    (target_kind = 'file' AND side IS NULL AND start_line IS NULL AND end_line IS NULL)
    OR (target_kind = 'line' AND side IN ('left','right')
        AND start_line IS NOT NULL AND start_line >= 1 AND end_line IS NULL)
    OR (target_kind = 'range' AND side IN ('left','right')
        AND start_line IS NOT NULL AND start_line >= 1
        AND end_line IS NOT NULL AND end_line >= start_line)
  ),
  CHECK (modified_at IS NULL OR modified_at >= created_at)
);
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO meta (key, value) VALUES ('schema_version', '3')
ON CONFLICT (key) DO UPDATE SET value = excluded.value;
```

- No scopes table and no branch/commit read predicate. `SELECT` loads every
  note of the project.
- `PRIMARY KEY (id)` only; no speculative indexes (no branch/commit/scope
  index). Add another index only with measured justification.
- `meta.schema_version = "3"` is written with `ON CONFLICT DO UPDATE` so a
  stamped database is never re-created as an older version. A failed create is
  not memoized as healthy and must never trigger a reset.
- Keep the target row mapping: file=`path`; line=`side,start_line`; range=
  `side,start_line,end_line` (domain forms `line` and `first`/`last`).
- Persist and round-trip origin metadata. New notes capture the composing
  context's origin (the review's, or the project's current worktree origin
  for home adds) when resolvable; edit/resolve preserve it. Rendering uses
  each note's own `commit_sha`; SQL NULL decodes to absence (nil), never a
  sentinel.
- Assign `created_at`/`modified_at` before the corresponding durable write so
  the cached and persisted values cannot diverge.
- Add `store.update` / `store.delete` / `store.resolve` keyed by project. After
  the DB write succeeds, commit a new cached note/list value and re-sort
  most-recent-first. Do not mutate caller-owned notes or expose a write-through
  table; failed durable writes leave visible state unchanged.

### 3.2 Canonical project identity

- Project identity is the **canonical Git project root**, used consistently for
  the DB filename, the cache key, and legacy-file matching.
- Canonicalization uses `vim.uv.fs_realpath` so aliases such as `/var` versus
  `/private/var` do not create accidental distinct projects.
- **Worktree decision (documented):** the identity derives from the repository's
  common Git dir: resolve `git -C root rev-parse --git-common-dir` to an
  absolute path, realpath it, then take the working-tree root Git reports from
  that location (`git -C <canonical git dir> rev-parse --show-toplevel`) and
  realpath that too. Worktrees of one repository therefore resolve to the main
  checkout's root and share one project DB, while unrelated roots and clones
  never merge. Verified usable with Git 2.56.1 (`.git` in the main worktree;
  the main repository's Git dir in linked worktrees). If `--git-common-dir`
  proves unusable in a supported environment, fall back to hashing the
  realpath'd toplevel and treat worktrees as distinct projects (flagged).
  - **Implementation note (Stage 3):** on Git 2.56.1 the documented
    `git -C <canonical git dir> rev-parse --show-toplevel` fails with
    "this operation must be run in a work tree", and a bare `--git-dir`
    toplevel is cwd-dependent. The implemented equivalent is
    `git --git-dir=<canonical common git dir> worktree list --porcelain`
    (cwd-independent; the main worktree is listed first per git-worktree(1)),
    realpath'd. `--path-format=absolute` is used for `--git-common-dir` with a
    plain-`--git-common-dir` fallback for older Git.
- `project_id` is the existing stable function fed the canonical root: the
  first 12 hex chars of `sha256(canonical_root)`. Keeping the hash input the
  canonical *root* (rather than the `.git` directory path) keeps `project_id`
  compatible with legacy filenames, so the one-time cleanup can recognize them.
- `storage.path_for(project_id)` must produce exactly `<project_id>.db`.

### 3.3 DB transport (unchanged decisions, win ÷ risk order)

Measured: one duckdb op ≈ 29 ms (≈27 ms CLI startup; spawn 1.4 ms);
`vim.json.decode` ≈ 0.28 ms / 64 KB (~1% of an op).

1. **Memoize `ensure_schema`** per project DB path — every steady-state op drops
   from 3 spawns (~95 ms) to 1 (~30 ms). Cache only successful schema
   creation/validation, retry after errors, invalidate on clear (including an
   already-absent file), and re-check file existence on a memo hit so external
   deletion followed by recreation bootstraps safely.
2. **`-readonly` on SELECTs** — shared lock so concurrent nvim instances can
   read. Pass it only once the DB file is known to exist (the existing-file meta
   check and post-ensure `select_all`); `-readonly` errors on a missing file.
   Writes never use it.
3. **Keep `-json` + spawn-per-op.** No persistent process, no CSV/list row
   protocol, no FFI binding. One CLI subprocess with a bounded timeout; retry
   only on lock contention. Make write success observable before announcing a
   saved note.
4. **Pin DuckDB v2.0.1 in both CI jobs** (replace `releases/latest`) + one
   output-shape stability test covering row keys, text/newlines, integers,
   booleans, and NULL.
5. **Stage 0 diagnostics:** `:DiffNotes diagnostics` runs `duckdb --version` and
   a trivial in-memory `SELECT 1`, returns actionable errors, and never
   resolves a project or touches a DiffNotes DB. This is decided, not optional.

### 3.4 Destructive legacy cleanup (one-time, user-authorized)

Trigger: **one-time v3 initialization cleanup for the current project.** The
first time a project's v3 database is initialized, if recognized legacy scoped
files for the same canonical project exist, DiffNotes asks the author once to
authorize deletion. Authorization deletes only recognized files; the one-time
record prevents re-prompting. A failure is reported honestly and is never
described as a successful migration. The record is **per process** (an
intentional gap): a fresh process re-prompts only if legacy files were left
behind by a decline or a partial failure, and is observably identical to a
persisted record once cleanup succeeds.

Recognition rules (exact):

- Legacy filenames are `<pid>-worktree-…`, `<pid>-detached-…`, `<pid>-commit-…`,
  `<pid>-range-…`, `<pid>-mergebase-…`, and the earlier branch-only
  `<pid>-<encoded-branch>`, where `pid` is the 12-hex project hash and the
  branch-only remainder does **not** start with one of the five kind keywords
  followed by `-`.
- Recognized suffixes: `.db` and `.db.wal` (the recognized sidecar).
- Only files starting with the **current canonical project's pid** are
  eligible. The project DB `<pid>.db` itself, other projects' files, unknown
  files, and review.nvim data are **never** touched.
- No rows are imported from legacy files into the v3 project database.
- Deletion failures are reported; no failure is presented as a successful
  cleanup or migration. Normal short-lived DuckDB processes are closed before
  deletion.

### 3.5 Rejected options (evidence recorded; re-raise only with new requirements)

- **Persistent async DB process.** Saves ~25–32 ms per user action —
  imperceptible at load-per-session / mutation-per-action frequency. A
  permanently-attached RW process takes the exclusive lock at startup and blocks
  all other processes (even readers); `clear` while attached orphans data into a
  deleted inode (data lost at exit). The only lock-safe variant is an in-memory
  CLI with per-request `ATTACH`/`DETACH` and a JSON ack protocol. Documented
  here; do not build.
- **Drop JSON for CSV/list rows.** A correct RFC 4180 parser is 7× slower than
  `vim.json.decode` (1.97 ms vs 0.28 ms) on 40% less data; both formats are
  corruptible by note text, untyped, and have no safe multi-statement framing.
  Negative win.
- **"Spawn on any diffbandit command".** Unsatisfiable without engine
  cooperation: `:DiffBanditGitLog` emits no event diffnotes can hook. Lazy spawn
  on first DB use is equivalent in cost anyway.
- **Row-based per-project clear.** Clearing by deleting rows instead of the
  file would still need sidecar handling and would not be more reliable than
  deleting the project DB. Confirmed clear deletes the project database itself
  (plus recognized sidecars).

## 4. Implementation sequence

Each stage is reviewable and keeps CI green. Docs-first stage 1 is this commit.

| Stage | Work | Evidence to pass |
|---|---|---|
| 1 | Docs + Allium: gap ledger, spec rewrite to the project-shared model, plan/help/README/AGENTS/xmind updates | `allium check`/`analyse`/`model`/`plan` green; `xmind validate` 0 errors; `git diff --check` clean |
| 2 | Quick-add refresh defect: after durable quick-add success, dispatch the open project browser projection through the existing `notes_changed` path (no second write) | Integrated test: open browser, quick-add through the real notes/command path, new row appears immediately without reload |
| 3 | Project identity + schema v3 + destructive legacy cleanup + project-wide clear (`scope.lua` → project identity + origin metadata; `storage.lua` → v3/cleanup/project clear) | Unit + headless integration on temporary Git repos and temporary XDG/DIFFNOTES paths: same project across branches/commits → one DB; aliases → one identity; legacy `.db`/`.wal` deletion without import; unrelated-file preservation; failed clear preserves state |
| 4 | Project-shared cache/browser/origin runtime (`store.lua` project cache; `session.lua`/`browser.lua`/`commands.lua`/`hooks.lua` project runtimes; origin capture and row rendering) | Browser/restart tests: every origin's notes visible in recency order; origin round-trips; row sha from note origin with `?` fallback; quick-add/clear refresh all project views |
| 5 | Tests: replace scope-isolation assertions with project-sharing/cross-project-isolation coverage; activate/re-derive obligation markers via `allium plan`/`diff` | Obligation reconciliation: every active obligation maps to a marker, no missing or stale IDs; `just test` green |
| 6 | Final review: independent spec/code alignment (`weed`), headless matrix against local + CI-pinned engine, PR/CI verification | `just test`/`just live*` green headless; `weed` clean; PR #4 checks green; final local HEAD == remote HEAD |

## 5. Modules

- **Modified** `lua/diffnotes/scope.lua` — project identity + origin metadata:
  canonical root (realpath + common Git dir), stable `project_id`, and capture
  of the current review origin (`branch_name`, `commit_oid`, `commit_sha`).
  Keeps the collision-safe filename encoding for legacy recognition.
- **Modified** `lua/diffnotes/storage.lua` — schema v3 creation, project DB
  path (`<project_id>.db`), origin column round-trip, recognized-sidecar clear,
  and the one-time legacy cleanup.
- **Modified** `lua/diffnotes/store.lua` — one project cache
  (`for_project`/`clear_project`), durable-before-visible mutations.
- **Modified** `lua/diffnotes/session.lua`, `lua/diffnotes/browser.lua`,
  `lua/diffnotes/commands.lua`, `lua/diffnotes/hooks.lua` — project-keyed
  runtimes, project load/refresh routing, origin capture on save, per-note
  origin row rendering, project-wide clear dispatch, quick-add refresh.
- **New** browser code stays as planned: `browser.lua` (port of
  `util/log_view.lua` patterns), `compose.lua` (modifiable pane), keyhelp,
  truncation, debounce as diffnotes-local equivalents; `diffnotes.diff` remains
  the only module that requires DiffBandit.
- **Tests**: replacement unit specs for scope→project identity, storage v3,
  legacy cleanup, project clear; updates to `browser_spec.lua`,
  `compose_spec.lua`, `storage_spec.lua`, `store_spec.lua`, `duckdb_spec.lua`,
  `commands`/`hooks` specs. Generated specs reconcile through the spec/diff
  process per `docs/generated-test-stages.md`.

## 6. Risks to engineer against

1. **Event loops**: browser re-render → jump → `FileChanged` → re-render.
   Mitigate with the debounce + "already at this note" early-exit + a
   `suppress_follow` flag for programmatic cursor moves.
2. **DuckDB discipline**: only session-open load, `R`, and mutations may touch
   the CLI; `CursorMoved`/`BufEnter` may not. Async writes are
   generation-guarded; visible cache values are replaced only after the write
   succeeds.
3. **Buffer identity**: `:bwipeout` of the list buffer while a dock is open —
   the `BufWipeout`-once path closes panes and flips `disposed`; late callbacks
   re-check it.
4. **Keymaps**: browser buffers get their own buffer-local maps + augroup
   cleanup; the pane-buffer displaced-map machinery in `keymaps.lua` stays
   untouched.
5. **Engine window churn**: the engine reshapes the tab on panel toggles/file
   switches; re-validate docks (a `shows()`-style predicate) and re-dock if the
   anchor died.
6. **Focus fights**: `notes.jump` moves the diff cursor; decide explicitly
   whether the list cursor stays or follows (engine's `sync_cursor` does the
   reverse deliberately).
7. **Multi-note locations and stale lines**: several notes can share a target;
   the detail pane shows siblings; jumping to a stale line surfaces the
   existing stale-location error.
8. **Full re-render discipline**: re-render only on mutation/width change,
   never on `CursorMoved`; keep rows cheap (one line each, truncated).
9. **Legacy deletion safety**: cleanup deletes only recognized legacy scoped
   `.db`/`.db.wal` files whose pid matches the current canonical project's pid.
   A file created under a non-canonical alias pid is simply **not recognized**
   (safe); the project DB `<pid>.db`, other projects, unknown files, and
   review.nvim data are never touched. Failures are reported, never presented
   as migration success.
10. **Alias canonicalization**: realpath the identity before hashing so
    `/var` vs `/private/var` cannot create distinct projects or unsafe deletion
    matches.
11. **Worktree identity**: linked worktrees resolve to the main checkout's
    root via the common Git dir; verify against the CI-pinned Git behavior and
    do not silently merge unrelated roots.
12. **Quick-add refresh**: quick-add must refresh an already-open project
    browser after durable success (existing defect; spec rule already requires
    it). Refresh marks and browsers only after the write succeeds — never a
    second write from completion effects.
13. **Project cache invalidation on clear**: schema memo and project cache
    invalidate only after durable clear success, including an already-absent
    file; a failed clear preserves both.
14. **Engine-version evidence**: CI still checks out `d760271`; final
    integration must select and pin a compatible engine SHA, rerun live suites
    against that exact revision, and record it.

## 7. Decided micro-decisions

- **Absent-origin display fallback: the literal `"?"`.** A note without
  `origin_commit_sha` renders `?` in the row's sha position; the sha is never
  borrowed from the viewer's current review and never re-resolved during
  rendering.
- **Home-browser composes capture the project's worktree origin.** A compose
  save outside any review re-resolves the project's current worktree origin at
  save time (never the runtime's possibly-stale scope); when it cannot be
  resolved the origin stays absent. Docked composes capture the dock's own
  review origin.
- **Worktree identity: canonical common Git dir.** Project identity derives
  from `git -C root rev-parse --git-common-dir` (resolved absolute +
  realpath, then the working-tree root Git reports from there), so worktrees
  of one repository share one project DB while unrelated roots/clones never
  merge (§3.2). Verified with Git 2.56.1.
- **Legacy cleanup trigger: one-time v3 initialization cleanup for the current
  project.** User-authorized, at most once per project, deleting only
  recognized legacy scoped files of the same canonical project (§3.4).
- **Resolved toggle: `<Space>`.** Buffer-local to diffnotes' read-only list.
  Live keyhelp must reflect remaps or disabling rather than hard-coding this
  default.
- **Resolved notes do not sink.** Recency (`modified_at ?? created_at`
  descending, `id` ascending) is the only order. This matches the Allium
  `RecencyThenStableId` invariant and generated ordering/resolve assertions.
- **Diagnostics ships in Stage 0.** It is a project-independent, read-only
  executable/query health check. It does not open a browser, repair storage,
  or alter legacy command behavior.

## 8. Phase 0 verification record (retained evidence)

- **Storage/migration:** the reviewed base persisted v1/v2 per-scope files;
  those observations remain valid as *legacy* behavior now superseded by v3 +
  one-time cleanup. DuckDB v2.0.1 probes, `-readonly` restrictions, and the
  `ensure_schema`-before-SELECTs ordering still apply to the single project DB.
- **Rows/scopes (legacy):** `model.lua` uses `line` and `first`/`last`, not the
  SQL `start_line`/`end_line` names. Origin metadata (branch/oid/sha) is
  captured at note creation from the resolved review origin, not re-resolved
  during rendering.
- **Browser evidence:** pinned engine `4523098:lua/diffbandit/util/log_view.lua`
  confirms one header row (`commits[N]` at N+1), `bufhidden=hide`, non-entering
  split windows, `shows()` validation, scheduled unused-buffer disposal,
  once-only `BufWipeout`, live keyhelp, and 150 ms idle follow. Its detail
  buffer is read-only, so compose needs a new lifecycle rather than a renamed
  detail pane.
- **Engine premise correction:** local `3ee98b8` is a verified descendant of
  `4523098`. `log_view.lua`, `keyhelp.lua`, `ui.lua`, and `config.lua` are
  unchanged between them; `events.lua` and `session/init.lua` have later
  changes. Pattern review used the required pinned revision; later live runs
  use the local descendant and are labeled accordingly.
- **CI premises:** both DuckDB install steps used `releases/latest` before
  Stage 0. The integration engine ref is `d760271`; changing that is deferred
  to the compatible-engine integration work, not hidden inside the DuckDB pin.
- **Design-artifact wording:** where the Archify cards say “line/hunk” or
  “resolve scope”, this plan's reviewed target-only anchor and note-resolution
  semantics take precedence. Visible refresh follows durable success.
- **Generated coverage:** the 147-marker staging described the superseded
  scope-keyed model. The spec rewrite re-derives obligations; reconciliation
  and marker updates land with the implementation stages per
  `docs/generated-test-stages.md`.
