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
local scope = "restart-test"
vim.env.DIFFNOTES_DATA_DIR = data_dir

local storage = require("diffnotes.storage")
local model = require("diffnotes.model")

local note = {
  id = "fixed-id",
  author = "tester",
  text = "survives restart",
  target = model.target_line("a.txt", "left", 2),
  created_at = 12345,
}
local ok, err = storage.insert(scope, note)
if not ok then
  error("write failed: " .. tostring(err))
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
