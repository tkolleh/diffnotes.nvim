-- restart_workflow.lua — two-process restart check.
--
-- This process writes a note to a fresh scope, then spawns a child Neovim to
-- read it back, proving notes survive a full process restart.
--
--   nvim --headless -u NONE -i NONE -l tests/restart_workflow.lua

local here = vim.fn.getcwd()
vim.opt.rtp:prepend(here)

local data_dir = vim.fn.tempname()
vim.fn.mkdir(data_dir, "p")
-- A realistic 12-hex project id: project keys are what persist across
-- processes, not branch or commit identities.
local scope = "feedfacebeef"
vim.env.DIFFNOTES_DATA_DIR = data_dir

local store = require("diffnotes.store")
local model = require("diffnotes.model")

local note = {
  id = "fixed-id",
  author = "tester",
  text = "survives restart",
  target = model.target_line("a.txt", "left", 2),
  created_at = 12345,
  branch_name = "origin-branch",
  commit_oid = string.rep("a", 40),
  commit_sha = "abc1234",
}
local added, err = store.add(scope, note)
if not added then
  error("write failed: " .. tostring(err))
end
added.text = "edited before restart"
added.modified_at = 12350
local updated, update_err = store.update(scope, added)
if not updated then
  error("update failed: " .. tostring(update_err))
end
local resolved, resolve_err = store.resolve(scope, "fixed-id", true, 12360)
if not resolved then
  error("resolve failed: " .. tostring(resolve_err))
end
local removed, remove_err = store.add(scope, {
  id = "deleted-id",
  author = "tester",
  text = "deleted before restart",
  target = model.target_file("a.txt"),
  created_at = 12340,
})
if not removed then
  error("second write failed: " .. tostring(remove_err))
end
local deleted, delete_err = store.delete(scope, "deleted-id")
if not deleted then
  error("delete failed: " .. tostring(delete_err))
end

-- A fresh Neovim process reads it back.
local env = vim.fn.environ()
env.DIFFNOTES_DATA_DIR = data_dir
env.DIFFNOTES_RESTART_SCOPE = scope
local obj = vim.system({ "nvim", "--headless", "-u", "NONE", "-i", "NONE",
  "-l", here .. "/tests/restart_read.lua" }, { env = env, text = true })
local res = obj:wait(30000)
if res.code ~= 0 then
  error("read process failed: " .. tostring(res.stderr))
end
print("RESTART PASS")
