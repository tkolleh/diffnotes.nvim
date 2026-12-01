-- restart_read.lua — read side of the restart check. Reads the note written by
-- restart_workflow.lua from DIFFNOTES_DATA_DIR and verifies it survived.

local here = vim.fn.getcwd()
vim.opt.rtp:prepend(here)

local scope = os.getenv("DIFFNOTES_RESTART_SCOPE") or "restart-test"
local storage = require("diffnotes.storage")

local notes, err = storage.select_all(scope)
if not notes then
  error("read failed: " .. tostring(err))
end
assert(#notes == 1, "expected 1 note, got " .. #notes)
assert(notes[1].text == "survives restart", "note text mismatch")
assert(notes[1].author == "tester", "author mismatch")
assert(notes[1].target.path == "a.txt", "path mismatch")
assert(notes[1].target.side == "left", "side mismatch")
assert(notes[1].target.line == 2, "line mismatch")
print("RESTART READ OK")
