--- hunknotes.target — resolve a note target from a pane snapshot.
---
--- Pure module: no editor UI, no database access, no I/O. Requires only
--- hunknotes.model and delegates every valid target back to it.
---
--- A snapshot is a plain table:
---
---   { side = "left" | "right" | nil, left_path = string|nil, right_path = string|nil }
---
--- On a rename, left_path is the old path and right_path is the new path; they
--- stay distinct. The snapshot's side selects which path anchors the note.

local model = require("hunknotes.model")

local M = {}

local SIDES = { [model.side.left] = true, [model.side.right] = true }

--- Resolve the side and anchor path for a snapshot, applying the shared guards
--- in order: side must be a diff pane; the selected path must be non-empty.
---@param snapshot table pane snapshot
---@return string|nil path resolved anchor path
---@return string|nil side resolved side
---@return string|nil error
local function resolve_path(snapshot)
  local side = snapshot and snapshot.side or nil
  if not SIDES[side] then
    return nil, nil, "not on a diff pane"
  end
  local path
  if side == model.side.left then
    path = snapshot.left_path
  else
    path = snapshot.right_path
  end
  if path == nil or path == "" then
    return nil, side, "no path for " .. side .. " pane"
  end
  return path, side, nil
end

--- Resolve a file target from a snapshot.
---@param snapshot table pane snapshot
---@return table|nil target
---@return string|nil error
function M.resolve_file(snapshot)
  local path, _, err = resolve_path(snapshot)
  if err then
    return nil, err
  end
  return model.target_file(path)
end

--- Resolve a line target from a snapshot.
---@param snapshot table pane snapshot
---@param line number one-based line number
---@return table|nil target
---@return string|nil error
function M.resolve_line(snapshot, line)
  local path, side, err = resolve_path(snapshot)
  if err then
    return nil, err
  end
  return model.target_line(path, side, line)
end

--- Resolve a range target from a snapshot. Reversed bounds are normalized by
--- the model (first <= last).
---@param snapshot table pane snapshot
---@param first number one-based first line
---@param last number one-based last line
---@return table|nil target
---@return string|nil error
function M.resolve_range(snapshot, first, last)
  local path, side, err = resolve_path(snapshot)
  if err then
    return nil, err
  end
  return model.target_range(path, side, first, last)
end

return M
