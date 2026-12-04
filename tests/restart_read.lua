-- restart_read.lua — read side of the restart check. Reads the project notes
-- written by restart_workflow.lua from HUNKNOTES_DATA_DIR and verifies both
-- branch-origin notes survived and are visible from a third branch label
-- (origin never filters reads).

local here = vim.fn.getcwd()
vim.opt.rtp:prepend(here)

local scope = os.getenv("HUNKNOTES_RESTART_SCOPE") or "feedfacebeef"
local viewer_branch = os.getenv("HUNKNOTES_RESTART_BRANCH") or "viewer-branch"
local storage = require("hunknotes.storage")

-- The viewer sits on a branch that wrote neither note: reads are keyed by the
-- project id alone, so both notes must still appear with their own origins.
assert(viewer_branch ~= "origin-branch" and viewer_branch ~= "other-origin-branch",
  "restart fixture must use a distinct viewer branch")

local notes, err = storage.select_all(scope)
if not notes then
  error("read failed: " .. tostring(err))
end
assert(#notes == 2, "expected 2 notes, got " .. #notes)
local by_id = {}
for _, note in ipairs(notes) do
  by_id[note.id] = note
end

local main = by_id["fixed-id"]
assert(main ~= nil, "main-origin note missing")
assert(main.text == "edited before restart", "updated note text mismatch")
assert(main.author == "tester", "author mismatch")
assert(main.target.path == "a.txt", "path mismatch")
assert(main.target.side == "left", "side mismatch")
assert(main.target.line == 2, "line mismatch")
assert(main.created_at == 12345, "creation timestamp mismatch")
assert(main.modified_at == 12360, "modification timestamp mismatch")
assert(main.resolved == true, "resolved flag mismatch")
assert(main.branch_name == "origin-branch", "origin branch mismatch")
assert(main.commit_oid == string.rep("a", 40), "origin oid mismatch")
assert(main.commit_sha == "abc1234", "origin sha mismatch")

local feature = by_id["feature-id"]
assert(feature ~= nil, "feature-origin note missing from the third branch")
assert(feature.text == "feature origin note", "feature text mismatch")
assert(feature.target.kind == "file" and feature.target.path == "b.txt",
  "feature target mismatch")
assert(feature.branch_name == "other-origin-branch", "feature origin branch mismatch")
assert(feature.commit_oid == string.rep("b", 40), "feature origin oid mismatch")
assert(feature.commit_sha == "bbb2222", "feature origin sha mismatch")
assert(feature.resolved == false, "feature resolved flag mismatch")

assert(by_id["deleted-id"] == nil, "deleted note must not resurrect")

assert(storage.path_for(scope) == storage.base_dir() .. "/feedfacebeef.db",
  "project database path is <project_id>.db")
print("RESTART READ OK")
