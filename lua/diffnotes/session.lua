--- diffnotes.session — session coordinator.
---
--- Tracks the attachment per tabpage: { tab, engine_session_id, git_root,
--- storage_scope, scope_label, generation }. Getters return value copies, never
--- live mutable tables, so a completion carrying a superseded generation cannot
--- mutate live state.

local M = {}

local attachments = {} -- tabpage -> attachment record
local pending_scope = nil -- scope staged before a review opens (consumed by the next SessionOpen)

--- Capture (or re-capture) the attachment for a tabpage from an engine snapshot
--- and an optional resolved scope. Re-capturing bumps the generation so stale
--- completions are superseded.
---@param tabpage number
---@param snapshot table engine snapshot ({ id, git_root, ... })
---@param scope table|nil ({ key, label })
---@return table attachment (value copy)
function M.capture(tabpage, snapshot, scope)
  local prev = attachments[tabpage]
  local generation = (prev and prev.generation or 0) + 1
  attachments[tabpage] = {
    tab = tabpage,
    engine_session_id = snapshot and snapshot.id or nil,
    git_root = snapshot and snapshot.git_root or nil,
    storage_scope = (scope and scope.key) or (snapshot and snapshot.git_root) or nil,
    scope_label = scope and scope.label or nil,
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
    git_root = a.git_root,
    storage_scope = a.storage_scope,
    scope_label = a.scope_label,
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

--- Stage a scope for the next review that opens. Consumed by the SessionOpen
--- handler so commit/range/merge-base reviews capture the right scope (the
--- engine opens sessions in a new tab, so the scope is not tab-addressed).
---@param scope table ({ key, label })
function M.set_pending_scope(scope)
  pending_scope = scope
end

--- Take and clear the staged scope, or nil.
---@return table|nil
function M.take_pending_scope()
  local scope = pending_scope
  pending_scope = nil
  return scope
end

--- Remove every attachment and pending scope (tests).
function M.reset()
  attachments = {}
  pending_scope = nil
end

return M
