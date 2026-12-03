# Generated Notes Browser Test Staging

The Allium propagation produced 147 obligation markers. Phase 0 preserves all 147:
16 remain in the active Plenary suite and 131 are isolated under `tests-future/`,
which is deliberately ignored and outside Plenary discovery. No generated assertion
was removed or weakened. The original mixed browser spec was split only at test-case
boundaries so its Stage 3, Stage 4, and Stage 5 behavior can turn red independently.

## Activation rule

At the start of a stage, move only that stage's files into `tests/`, run `just test`,
and commit the activated specs with that stage. Do not commit or activate later-stage
files early. `tests/browser_helpers.lua` arrives with Stage 3 and is shared by the
Stage 4 and Stage 5 specs.

| Stage | Preserved path(s) | Obligation markers | Handoff |
|---|---|---:|---|
| 1 | `tests-future/stage1/scope_metadata_spec.lua` | 3 | Activate as `tests/scope_metadata_spec.lua`. Update the older worktree key assertions in `tests/scope_spec.lua` when branch+commit identity lands. |
| 2 | none generated | 0 | Add real v1→v2 migration, v2 round-trip, mutation, recency, unsupported-schema, and failed-mutation preservation specs. Marker coverage alone is not storage-v2 coverage. |
| 3 | `tests-future/stage3/browser_spec.lua`, `tests-future/stage3/browser_helpers.lua` | 32 | Activate both under `tests/`. Covers presentation, open/load/reload, detail/help, and disposal/reset without dock/follow behavior. |
| 4 | `tests-future/stage4/browser_jump_spec.lua`, `tests-future/stage4/compose_spec.lua` | 52 | Activate both under `tests/` after Stage 3 supplies the shared helper. |
| 5 | `tests-future/stage5/browser_dock_spec.lua`, `tests-future/stage5/browser_follow_spec.lua`, `tests-future/stage5/config_spec.lua` | 42 | Activate all three under `tests/`. Dock disposal coverage stays here because it requires a real dock transition. |
| 6 | `tests-future/stage6/commands_spec.lua` | 2 | Merge its bare-browser and removed-list cases into the active `tests/commands_spec.lua`; retain the Stage 0 diagnostics and add/file cases. Remove only the two temporary compatibility cases that assert bare-open and retained-list behavior. |

The 16 active markers are in `tests/commands_spec.lua` (1), `tests/jump_spec.lua`
(1), `tests/model_spec.lua` (7), `tests/notes_spec.lua` (2), `tests/scope_spec.lua`
(1), `tests/storage_spec.lua` (3), and `tests/store_spec.lua` (1). The two Stage 0
compatibility command cases have no obligation markers and intentionally prevent the
Stage 6 command rerouting from landing early.
