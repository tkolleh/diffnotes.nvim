--- diffnotes.session — session coordinator.
---
--- Tracks the attachment per tabpage: { tab, engine_session_id, storage_scope,
--- generation }. Getters return value copies, never live mutable tables, so a
--- completion carrying a superseded generation cannot mutate live state.

local M = {}

local attachments = {} -- tabpage -> attachment record

--- Capture (or re-capture) the attachment for a tabpage from an engine
--- snapshot. Re-capturing bumps the generation so stale completions are
--- superseded.
---@param tabpage number
---@param snapshot table engine snapshot ({ id, git_root, ... })
---@return table attachment (value copy)
function M.capture(tabpage, snapshot)
  local prev = attachments[tabpage]
  local generation = (prev and prev.generation or 0) + 1
  attachments[tabpage] = {
    tab = tabpage,
    engine_session_id = snapshot and snapshot.id or nil,
    -- Order 2 scope is the stable project identity (git root). Order 3 refines
    -- this to a branch/revision scope.
    storage_scope = snapshot and snapshot.git_root or nil,
    generation = generation,
  }
  return M.get(tabpage)
end

--- The attachment for a tabpage (a value copy), or nil.
---@param tabpage number
---@return table|nil
function M.get(tabpage)
  local a = attachments[tabpage]
  if not a then
    return nil
  end
  return {
    tab = a.tab,
    engine_session_id = a.engine_session_id,
    storage_scope = a.storage_scope,
    generation = a.generation,
  }
end

--- True if `generation` is still the current generation for tabpage.
---@param tabpage number
---@param generation number
---@return boolean
function M.is_current(tabpage, generation)
  local a = attachments[tabpage]
  return a ~= nil and a.generation == generation
end

--- Detach a tabpage (clear its attachment).
---@param tabpage number
function M.detach(tabpage)
  attachments[tabpage] = nil
end

--- Every attached tabpage (a new array).
---@return number[]
function M.attached_tabs()
  local tabs = {}
  for tabpage in pairs(attachments) do
    tabs[#tabs + 1] = tabpage
  end
  return tabs
end

--- Remove every attachment (tests).
function M.reset()
  attachments = {}
end

return M
