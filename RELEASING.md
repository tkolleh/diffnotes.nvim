# Releasing

diffnotes.nvim is versioned from `main`. Releases are cut by hand; no
release automation is configured yet (that decision is deliberate — see below).

## The v0.1.0 gate

Before tagging `v0.1.0`, all of the following must hold on a reviewed commit:

1. `just test` (unit suite) is green.
2. `just live`, `just revisions`, and `just restart` are green against the real
   DiffBandit engine at the pinned SHA recorded in `.github/workflows/ci.yml`.
3. A clean installation outside the maintainer's directory can run the
   documented workflow and locate its data (see `:help diffnotes-install`).

## Cutting a release

1. Merge the reviewed commit to `main`.
2. Tag and push: `git tag v0.1.0 && git push origin v0.1.0`.
3. Create the GitHub release from the tag, with the notes generated from the
   changelog.

## Versioning and rollback

- Releases are SemVer. The first release is `v0.1.0`.
- Rollback is uncomplicated: disable the plugin or revert the release; the
  DuckDB note database is left intact and can be reused.

## Deliberately deferred

- Release automation (release-please) and write-scoped tokens are not set up.
  If adopted later, start a fresh manifest and changelog — do not inherit a
  predecessor version or automation.
