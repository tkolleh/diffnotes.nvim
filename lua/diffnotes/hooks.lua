--- diffnotes.hooks — engine event handlers (attach / refresh / detach).

local diff = require("diffnotes.diff")
local session = require("diffnotes.session")
local store = require("diffnotes.store")
local marks = require("diffnotes.marks")
local keymaps = require("diffnotes.keymaps")
local config = require("diffnotes.config")
local commands = require("diffnotes.commands")

local M = {}

--- Build the buffer-local mapping specs for a diff session. The right-hand
--- sides call the same command handlers as the `:DiffNotes` commands.
---@return table[]
local function keymap_specs()
  local k = config.get().keymaps
  return {
    {
      mode = "n",
      lhs = k.add,
      desc = "DiffNotes: add note",
      rhs = function()
        commands.add(nil)
      end,
    },
    {
      mode = "v",
      lhs = k.add,
      desc = "DiffNotes: add range note",
      rhs = function()
        local s = vim.fn.getpos("'<")
        local e = vim.fn.getpos("'>")
        commands.add({ first = s[2], last = e[2] })
      end,
    },
    {
      mode = "n",
      lhs = k.file,
      desc = "DiffNotes: add file note",
      rhs = function()
        commands.file()
      end,
    },
  }
end

local function refresh(tabpage, snapshot)
  local att = session.get(tabpage)
  if not att then
    return
  end
  marks.refresh(tabpage, snapshot, store.for_scope(att.storage_scope))
end

local function detach(tabpage)
  keymaps.clear(tabpage)
  marks.clear(tabpage)
  session.detach(tabpage)
end

--- Attach to a freshly opened session (kind "diff" only).
---@param snapshot table engine snapshot
function M.on_session_open(snapshot)
  if not snapshot or snapshot.kind ~= "diff" then
    return
  end
  local tabpage = snapshot.tabpage
  session.capture(tabpage, snapshot)
  keymaps.setup(tabpage, snapshot, keymap_specs())
  refresh(tabpage, snapshot)
end

--- Re-read the session's buffers and re-render after a file change.
---@param data table ({ tabpage, ... })
function M.on_file_changed(data)
  if not data then
    return
  end
  local snapshot = diff.get_session(data.tabpage)
  if not snapshot or snapshot.kind ~= "diff" then
    return
  end
  keymaps.setup(data.tabpage, snapshot, keymap_specs())
  refresh(data.tabpage, snapshot)
end

--- Detach when the engine closes the session.
---@param data table ({ tabpage, ... })
function M.on_session_close(data)
  if not data then
    return
  end
  detach(data.tabpage)
end

--- Fallback for tab close: detach any attachment whose tab no longer exists.
function M.on_tab_closed()
  for _, tabpage in ipairs(session.attached_tabs()) do
    if not vim.api.nvim_tabpage_is_valid(tabpage) then
      detach(tabpage)
    end
  end
end

return M
