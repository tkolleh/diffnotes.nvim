# Generated Notes Browser Test Staging

The Allium propagation originally produced 147 obligation markers for the
**scope-keyed** model, and Stage 6 had activated all 147 with 0 preserved under
`tests-future/`. That staging described per-scope identity, per-scope
projections, per-scope clear, and lossless scope upgrades.

The project-shared spec rewrite (docs-first stage, 2026-12-03) replaced the
superseded model: `NoteScope`/scope isolation is gone; `Project` identity,
informational origin metadata, project-shared browsers, project-wide confirmed
clear, and one-time legacy cleanup are in. `allium plan` now derives
**155 obligations** (check/analyse/model all clean). Obligations removed by the
rewrite are removed deliberately through the spec/diff process — they are not
hidden in ignored files or weakened to make tests pass.

## Activation rule

At the start of a stage, move only that stage's files into `tests/`, run `just test`,
and commit the activated specs with that stage. Do not commit or activate later-stage
files early. `tests/browser_helpers.lua` arrives with the browser stage and is shared
by the later browser specs.

## Reconciliation plan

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
  project projections are added with the implementation stages.
- **Timing.** Reconciliation and marker updates land with the implementation
  stages (project identity/schema v3/clear/cleanup, then runtime/browser), not
  in the docs-first commit.

| Stage | Test work | Obligation markers | Handoff |
|---|---|---:|---|
| 1 (docs) | Allium spec rewrite re-derives obligations; no test files change | 155 derived (spec) | Save `allium plan` output for later stages' reconciliation. |
| 2 (quick-add fix) | Integrated quick-add-refresh regression through the real notes/command path | existing `QuickAddingNote`/`RefreshingOpenBrowsers` markers stay active | No new preserved files; assertion added to the active browser/commands specs. |
| 3 (storage) | Replace scope-identity/storage specs: project identity + aliases/worktrees, schema v3 round-trip, legacy cleanup (delete, no-import, WAL, unrelated preservation, failure), project-wide clear | replace scope-isolation markers; add project/cleanup markers | Activate/rewrite `tests/scope_spec.lua` → project-identity spec, `tests/storage_spec.lua` → v3 + cleanup + clear. |
| 4 (runtime) | Project cache/browser/origin specs: cross-origin visibility, origin-preserving edit/resolve, row origin sha + `?` fallback, refresh all project views | replace scope-keyed-runtime markers; add origin/cross-origin markers | Update `tests/browser_spec.lua`, `tests/compose_spec.lua`, `tests/store_spec.lua`, commands/hooks specs. |
| 5 (reconcile) | Run `allium diff`/reconciliation over the final marker set | every active obligation maps to a marker; no missing or stale IDs | Final audit: 0 missing, 0 stale; obsolete markers removed via spec/diff, not skipped. |

Final audit target: every obligation in the rewritten spec maps to exactly one
active test marker; every removed obligation is accounted for as a requirements
change in the spec diff; nothing is hidden in ignored files.
