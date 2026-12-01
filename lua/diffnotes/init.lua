--- diffnotes.nvim — file, line, and range notes for DiffBandit in Neovim.
---
--- Public entry point. Loading this module must be quiet: it registers no
--- mappings, starts no timers, reads no database, and opens no tab. `setup()`
--- is idempotent.

local M = {}

-- Private state: configuration and tab state never escape this module.
local H = {
  config = {},
}

--- Default configuration. No options are defined yet (pre-release).
M.defaults = {}

--- Configure diffnotes. Idempotent: a repeated call merges options and must
--- not duplicate mappings or autocmds (none are registered yet).
---@param opts? table
---@return table M
M.setup = function(opts)
  opts = opts or {}
  H.config = vim.tbl_deep_extend("force", M.defaults, H.config, opts)
  return M
end

return M
