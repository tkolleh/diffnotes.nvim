--- diffnotes.commands — user command handlers.
---
--- Commands and keymaps call the same actions (diffnotes.notes); this module
--- only owns the prompt-and-report UX around them.

local diff = require("diffnotes.diff")
local notes = require("diffnotes.notes")

local M = {}

local function current_tab()
  return vim.api.nvim_get_current_tabpage()
end

--- Open a working-tree diff via the engine.
function M.open()
  if not diff.available() then
    vim.notify("diffnotes: DiffBandit is not installed", vim.log.levels.ERROR)
    return
  end
  local _, err = diff.open_worktree()
  if err then
    vim.notify("diffnotes: " .. tostring(err), vim.log.levels.ERROR)
  end
end

local function prompt_add(opts)
  vim.ui.input({ prompt = "Note: " }, function(text)
    if text == nil or text == "" then
      return -- cancelled or empty: no note
    end
    local note, err = notes.add(current_tab(), text, opts)
    if not note then
      vim.notify("diffnotes: " .. (err or "could not add note"), vim.log.levels.ERROR)
    end
  end)
end

--- Add a line note, or a range note when `range` is given.
---@param range table|nil ({ first, last })
function M.add(range)
  prompt_add({ range = range })
end

--- Add a file note.
function M.file()
  prompt_add({ file = true })
end

return M
