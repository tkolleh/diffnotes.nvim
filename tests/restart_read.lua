-- restart_read.lua — read side of the restart check. Reads the note written by
-- restart_workflow.lua from DIFFNOTES_DATA_DIR and verifies it survived.

local here = vim.fn.getcwd()
vim.opt.rtp:prepend(here)

local scope = os.getenv("DIFFNOTES_RESTART_SCOPE") or "feedfacebeef"
local storage = require("diffnotes.storage")

local notes, err = storage.select_all(scope)
if not notes then
  error("read failed: " .. tostring(err))
end
assert(#notes == 1, "expected 1 note, got " .. #notes)
assert(notes[1].id == "fixed-id", "note id mismatch")
assert(notes[1].text == "edited before restart", "updated note text mismatch")
assert(notes[1].author == "tester", "author mismatch")
assert(notes[1].target.path == "a.txt", "path mismatch")
assert(notes[1].target.side == "left", "side mismatch")
assert(notes[1].target.line == 2, "line mismatch")
assert(notes[1].created_at == 12345, "creation timestamp mismatch")
assert(notes[1].modified_at == 12360, "modification timestamp mismatch")
assert(notes[1].resolved == true, "resolved flag mismatch")
assert(notes[1].branch_name == "origin-branch", "origin branch mismatch")
assert(notes[1].commit_oid == string.rep("a", 40), "origin oid mismatch")
assert(notes[1].commit_sha == "abc1234", "origin sha mismatch")
assert(storage.path_for(scope) == storage.base_dir() .. "/feedfacebeef.db",
  "project database path is <project_id>.db")
print("RESTART READ OK")
