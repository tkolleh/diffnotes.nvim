--- diffnotes.notes — note actions.
---
--- Resolves a target from the current pane, builds a note with a stable id,
--- persists it, and re-renders marks. Pure target resolution is delegated to
--- diffnotes.target.

local diff = require("diffnotes.diff")
local target = require("diffnotes.target")
local model = require("diffnotes.model")
local store = require("diffnotes.store")
local session = require("diffnotes.session")
local marks = require("diffnotes.marks")
local export_mod = require("diffnotes.export")

local M = {}

-- Stable, collision-resistant note id: survives restarts (unlike a counter).
local function next_id()
  local seed = table.concat({
    tostring(os.time()),
    tostring(vim.uv.os_getpid()),
    tostring(vim.uv.hrtime()),
    tostring(math.random(0, 2^53)),
  }, ":")
  return vim.fn.sha256(seed):sub(1, 32)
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

--- Add a note for `tabpage`, persist it in the current scope, and re-render.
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
  note.created_at = os.time()
  local stored, serr = store.add(att.storage_scope, note)
  if not stored then
    return nil, serr
  end
  marks.refresh(tabpage, diff.get_session(tabpage), store.for_scope(att.storage_scope))
  return stored
end

--- List the current scope's notes.
---@param tabpage number
---@return table[]|nil
---@return string|nil
function M.list(tabpage)
  local att = session.get(tabpage)
  if not att then
    return nil, "no diffnotes attachment"
  end
  return store.for_scope(att.storage_scope)
end

--- Jump to a note's location: go to its file, then land on its side and line.
--- A failed jump leaves focus and cursor untouched. A stale line is reported,
--- never silently rewritten.
---@param tabpage number
---@param note table
---@return boolean|nil
---@return string|nil
function M.jump(tabpage, note)
  local t = note.target
  local ok = diff.jump_to_file(tabpage, t.path)
  if not ok then
    return nil, "file not in the review: " .. t.path
  end
  -- A same-entry reload does not emit DiffBanditFileChanged (the engine now
  -- fires precise file events), so re-render marks directly. On a real file
  -- switch the event-driven refresh also runs; this one is then an idempotent
  -- no-op.
  local att = session.get(tabpage)
  if att then
    marks.refresh(tabpage, diff.get_session(tabpage), store.for_scope(att.storage_scope))
  end
  if t.kind == "file" then
    return true -- a file note has no side or line
  end
  local snapshot = diff.get_session(tabpage)
  if not snapshot then
    return nil, "session gone"
  end
  local bufnr = (t.side == "left") and snapshot.left_buf or snapshot.right_buf
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil, "pane not found for " .. tostring(t.side) .. " side"
  end
  local line = (t.kind == "line") and t.line or t.first
  if line > vim.api.nvim_buf_line_count(bufnr) then
    return nil, ("stale location: %s line %d no longer exists"):format(t.path, line)
  end
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  return true
end

--- Render the current scope's notes as deterministic Markdown.
---@param tabpage number
---@return string|nil
---@return string|nil
function M.export_markdown(tabpage)
  local att = session.get(tabpage)
  if not att then
    return nil, "no diffnotes attachment"
  end
  local list = store.for_scope(att.storage_scope)
  if #list == 0 then
    return nil, "no notes to export"
  end
  return export_mod.export(list)
end

return M
