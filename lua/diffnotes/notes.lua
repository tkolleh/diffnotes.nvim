--- diffnotes.notes — note actions.
---
--- Resolves a target from the current pane, builds a note, stores it in the
--- current scope, and re-renders marks. Pure target resolution is delegated to
--- diffnotes.target.

local diff = require("diffnotes.diff")
local target = require("diffnotes.target")
local model = require("diffnotes.model")
local store = require("diffnotes.store")
local session = require("diffnotes.session")
local marks = require("diffnotes.marks")

local M = {}

local id_counter = 0
local function next_id()
  id_counter = id_counter + 1
  return string.format("note-%d", id_counter)
end

local function default_author()
  return vim.env.USER or "local"
end

--- Resolve a target from the current cursor/selection in `tabpage`.
---@param tabpage number
---@param range table|nil ({ first, last })
---@param file boolean add a file note (ignores line/range)
---@return table|nil target
---@return string|nil error
function M.resolve(tabpage, range, file)
  local snapshot = diff.get_session(tabpage)
  if not snapshot then
    return nil, "no active DiffBandit session"
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local side = diff.side_for_buffer(tabpage, bufnr)
  local left_path, right_path = diff.get_paths(tabpage)
  local snap = { side = side, left_path = left_path, right_path = right_path }
  if file then
    return target.resolve_file(snap)
  end
  if range and range.first and range.last and range.first ~= range.last then
    return target.resolve_range(snap, range.first, range.last)
  end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  return target.resolve_line(snap, line)
end

--- Add a note for `tabpage` and store it in the current scope, then re-render.
---@param tabpage number
---@param text string note body
---@param opts? table ({ range, file, author })
---@return table|nil note
---@return string|nil error
function M.add(tabpage, text, opts)
  opts = opts or {}
  local att = session.get(tabpage)
  if not att then
    return nil, "no diffnotes attachment"
  end
  if text == nil or text == "" then
    return nil, "empty note"
  end
  local t, err = M.resolve(tabpage, opts.range, opts.file)
  if not t then
    return nil, err
  end
  local note, nerr = model.note(next_id(), opts.author or default_author(), text, t)
  if not note then
    return nil, nerr
  end
  store.add(att.storage_scope, note)
  marks.refresh(tabpage, diff.get_session(tabpage), store.for_scope(att.storage_scope))
  return note
end

return M
