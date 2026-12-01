local plenary_dir = os.getenv("PLENARY_DIR") or "/tmp/plenary.nvim"
if vim.fn.isdirectory(plenary_dir) == 0 then
  vim.fn.system({ "git", "clone", "https://github.com/nvim-lua/plenary.nvim", plenary_dir })
end

-- Isolate this process's DiffNotes data dir from the real XDG path. Plenary
-- runs each spec file as its own concurrent `nvim --headless` subprocess, each
-- re-running this file; always mint a fresh one so no two processes share it.
vim.env.DIFFNOTES_DATA_DIR = vim.fn.tempname()

vim.opt.rtp:append(".")
vim.opt.rtp:append(plenary_dir)

vim.cmd("runtime plugin/plenary.vim")
require("plenary.busted")
