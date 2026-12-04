# Generated Notes Browser Test Staging

The Allium propagation originally produced 147 obligation markers for the
**scope-keyed** model, and the old Stage 6 had activated all 147 with 0
preserved under `tests-future/`. That staging described per-scope identity,
per-scope projections, per-scope clear, and lossless scope upgrades.

The project-shared spec rewrite (docs-first stage, 2026-12-03) replaced the
superseded model: `NoteScope`/scope isolation is gone; `Project` identity,
informational origin metadata, project-shared browsers, project-wide confirmed
clear, and one-time legacy cleanup are in. `allium plan` derives
**155 obligations** (check/analyse/model all clean). Obligations removed by the
rewrite are removed deliberately through the spec/diff process — they are not
hidden in ignored files or weakened to make tests pass.

## Activation rule

At the start of a stage, move only that stage's files into `tests/`, run `just test`,
and commit the activated specs with that stage. Do not commit or activate later-stage
files early. `tests/browser_helpers.lua` arrived with the browser stage and is shared
by the later browser specs.

## Final reconciliation (Stage 5, completed)

`allium plan` on the rewritten spec derives exactly **155 obligations** (verified
2026-12-03 against `/Users/tkolleh/ws/review.nvim/main.diffbandit/specs/diffnotes-browser.allium`;
fresh plan output is byte-identical in IDs to the Stage 1 plan copy
`allium-plan-v2.json`, so nothing drifted between Stage 1 and Stage 5).

Marker reconciliation result: **155/155 active obligations mapped, 0 missing,
0 stale.** Every `-- obligation: <id>` marker in `tests/*.lua` names a plan
obligation ID; every plan obligation ID appears in exactly one marker.

`allium diff` (old 147-obligation plan vs the rewritten 155-obligation plan)
accounts for the change:

- **Removed via the spec diff (9):** `entity-fields.NoteScope`,
  `entity-optional.NoteScope.branch_name`, `entity-relationship.NoteScope.browsers`,
  `entity-relationship.NoteScope.notes`,
  `invariant.ComposeDraft.EditDraftRetainsNoteScopeAndAnchor`,
  `invariant.NotesBrowser.OpenBrowserRowsMatchScope`, `invariant.OneBrowserPerScope`,
  `invariant.ScopeIdentityIsUnique`, `rule-success.ClearingConfirmedScope`.
  These encoded the superseded per-scope model (scope isolation, scope-keyed
  runtimes, scope clear). Their markers were replaced, not skipped:
  `...RetainsNoteScopeAndAnchor` → `invariant.ComposeDraft.EditDraftRetainsNoteProjectAndAnchor`
  (compose_spec), scope isolation → `invariant.ProjectIdentityIsUnique`
  (browser_project_sharing_spec + project_git_integration_spec), scope clear →
  `rule-success.ClearingConfirmedProject` (browser_clear_command_spec +
  storage_v3_spec).
- **Added by the rewrite (17):** project identity/fields, origin optionality,
  project relationships, project invariants, the `CleaningUpLegacyScopedStorage`
  rule set, and `rule-success.ClearingConfirmedProject`. Each has a marker on a
  test that exercises it (scope_spec, storage_v3_spec, browser_project_sharing_spec,
  legacy_cleanup_spec, browser_clear_command_spec, browser_cross_origin_compose_spec).
- **Modified (10):** mostly the same IDs with wording-only changes in the spec.
- **Contract-embedded invariants:** `@invariant RecencyThenStableId`,
  `@invariant TargetAndOriginRowFormat`, and `@invariant ResolvedRowsAreStruckThrough`
  live inside `contract NoteListPresentation`; allium 3.7.2 does not emit plan
  obligations for contract-embedded invariants. They are verified by the
  `contract-signature.NoteListPresentation.{order_notes,row_text,row_strikethrough}`
  markers and their dedicated tests (browser_spec).

### Coverage matrix (13 required areas)

| # | Area | Specs |
|---|---|---|
| 1 | One project across branches/commits: same DB path, cache, browser notes | `browser_project_sharing_spec`, `project_git_integration_spec` (real git, busted), `live_revisions.lua` (real engine) |
| 2 | Different projects isolated | `browser_project_sharing_spec`, `storage_spec`, `store_spec`, `project_git_integration_spec` (clone) |
| 3 | Canonical path aliases: symlink + `/var`-style | `scope_spec` (symlink), `project_git_integration_spec` (symlink + `/var`↔`/private/var` via $TMPDIR), worktree sharing in both |
| 4 | Fresh v3 creation, origin/target/timestamp round-trip | `storage_v3_spec` |
| 5 | Edit/resolve preserve origin; rows use the note's own sha | `storage_v3_spec`, `browser_stage4_runtime_spec`, `browser_spec` (differing-sha + `?` fallback), `live_browser.lua` |
| 6 | Recency + id tiebreak, no resolved sink | `storage_v3_spec`, `store_spec`, `browser_spec`, `browser_project_sharing_spec`, `browser_cross_origin_compose_spec` |
| 7 | Project-wide clear across branches, failure preservation, other-project byte safety | `storage_v3_spec` (byte-for-byte other project), `browser_clear_command_spec` (cross-branch visible clear, failure, decline) |
| 8 | Legacy DB/WAL deletion, no import, unrelated preservation, failures, WAL-only, kind-pattern edges | `legacy_cleanup_spec` (incl. orphan `.db.wal`, ambiguous `detached-x`, bare `worktree` branch, trailing junk, single-oid range, project-WAL pattern) |
| 9 | Quick-add refreshes an open browser, no duplicate write, project keying | `browser_quick_add_refresh_spec` |
| 10 | Compose add/edit/delete/resolve across review tabs share one projection | `browser_cross_origin_compose_spec` (two docks, differing origins) |
| 11 | CursorMoved cache-only, never queries DuckDB or re-renders | `browser_follow_runtime_spec` (stub-verified `storage.select_all` error injection), `browser_runtime_spec` |
| 12 | Restart persistence + project-shared visibility across branches | `restart_workflow.lua` + `restart_read.lua` (child process reads both branch-origin notes from a third branch label) |
| 13 | Dock/follow/disposal correct with project runtimes | `browser_dock_spec`, `browser_dock_runtime_spec`, `browser_follow_spec`, `browser_follow_runtime_spec`, `browser_handoff_spec`, `browser_stage4_runtime_spec`, `live_browser.lua` |

### Stage 5 fixes found by the final review

The final adversarial review found one code defect and fixed it:

- **Compose origin staleness (spec: `SavingNewDraft` / `MutationsPreserveNoteOrigin`).**
  The shared runtime's stored scope keeps the origin of whichever review last
  opened/reopened it; docking a second review of the same project never replaces
  it, so a compose add in a second dock stamped the FIRST opener's branch/sha.
  `lua/hunknotes/browser.lua` now captures the origin from the composing dock's
  own review attachment (`compose_origin`), and the pure `save_new` transition
  accepts an explicit `event.origin` (an all-nil origin for home-browser composes
  leaves the fields empty, matching the spec's "outside a review origin is
  absent"). Regression coverage: `browser_cross_origin_compose_spec`,
  `browser_project_sharing_spec` (docked origin passthrough + home-absent).

## Reconciliation plan (historical)

- **Marker re-derivation.** Run `allium plan` on the rewritten spec, diff the new
  obligations against the old marker set, and reconcile each difference as
  either a requirements change (scope isolation → project sharing; lossless
  upgrade → delete-without-import) or an obligation that remains valid
  (quick-add refresh, ordering, browser lifecycle, mutation safety).
- **Obsolete markers.** Markers asserting per-scope isolation, scope-keyed
  browser runtimes, scope clear, and v1→v2 lossless upgrades are **removed
  through the spec/diff process**, not commented out or skipped.
- **New markers.** Markers for project identity (alias/worktree
  canonicalization), schema v3 round-trip of origin fields, project-wide clear
  across branches, one-time legacy cleanup (recognized `.db`/`.wal` deletion,
  no import, unrelated-file preservation, failure reporting), and cross-origin
  project projections were added with the implementation stages.
- **Timing.** Reconciliation and marker updates landed with the implementation
  stages (project identity/schema v3/clear/cleanup, then runtime/browser, then
  the final Stage 5 audit).

| Stage | Test work | Obligation markers | Handoff |
|---|---|---:|---|
| 1 (docs) | Allium spec rewrite re-derives obligations; no test files change | 155 derived (spec) | Save `allium plan` output for later stages' reconciliation. |
| 2 (quick-add fix) | Integrated quick-add-refresh regression through the real notes/command path | `QuickAddingNote`/`RefreshingOpenBrowsers` markers stay active | No new preserved files; assertion added to the active browser/commands specs. |
| 3 (storage) | Replace scope-identity/storage specs: project identity + aliases/worktrees, schema v3 round-trip, legacy cleanup (delete, no-import, WAL, unrelated preservation, failure), project-wide clear | replace scope-isolation markers; add project/cleanup markers | `tests/scope_spec.lua` → project-identity spec, `tests/storage_spec.lua` → v3 + cleanup + clear. |
| 4 (runtime) | Project cache/browser/origin specs: cross-origin visibility, origin-preserving edit/resolve, row origin sha + `?` fallback, refresh all project views | replace scope-keyed-runtime markers; add origin/cross-origin markers | Update `tests/browser_spec.lua`, `tests/compose_spec.lua`, `tests/store_spec.lua`, commands/hooks specs. |
| 5 (final audit) | Cross-origin compose spec, real-git integration spec, legacy edge cases, clear byte-safety, restart cross-branch checks, marker reconciliation, compose-origin fix | **155/155 mapped, 0 missing, 0 stale** | Done. |

Final audit target: every obligation in the rewritten spec maps to exactly one
active test marker; every removed obligation is accounted for as a requirements
change in the spec diff; nothing is hidden in ignored files.
