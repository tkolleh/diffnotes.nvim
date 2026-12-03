--- diffnotes.session — session coordinator.
---
--- Tracks attachments per tabpage and complete scopes per canonical project key.
--- Detaching a review removes only its attachment; scope values and monotonic
--- generation counters survive. Getters return deep value copies so callers
--- cannot mutate live state and stale completions cannot become current again.

local M = {}

local attachments = {} -- tabpage -> attachment record
local scopes = {} -- canonical scope key -> complete scope value
local generations = {} -- tabpage -> last issued generation, including detached tabs
local pending_scope = nil -- scope staged before a review opens (consumed by the next SessionOpen)
local pending_handoff = nil -- one-shot { scope, browser_generation } for home -> dock handoff

local function scope_key(scope)
  return scope and (scope.identity or scope.key) or nil
end

--- Capture (or re-capture) the attachment for a tabpage from an engine snapshot
--- and an optional resolved scope. Re-capturing always issues a new generation,
--- including when the previous attachment was detached.
---@param tabpage number
---@param snapshot table engine snapshot ({ id, git_root, ... })
---@param scope table|nil complete resolved scope
---@return table attachment (deep value copy)
function M.capture(tabpage, snapshot, scope)
  local generation = (generations[tabpage] or 0) + 1
  generations[tabpage] = generation

  local key = scope_key(scope)
  if key then
    scopes[key] = vim.deepcopy(scope)
  end
  attachments[tabpage] = {
    tab = tabpage,
    engine_session_id = snapshot and snapshot.id or nil,
    git_root = snapshot and snapshot.git_root or nil,
    storage_scope = key or (snapshot and snapshot.git_root) or nil,
    scope_label = scope and scope.label or nil,
    scope = scope and vim.deepcopy(scope) or nil,
    generation = generation,
  }
  return M.get(tabpage)
end

--- The attachment for a tabpage (a deep value copy), or nil.
---@param tabpage number
---@return table|nil
function M.get(tabpage)
  local attachment = attachments[tabpage]
  if not attachment then
    return nil
  end
  return vim.deepcopy(attachment)
end

--- The preserved scope for a canonical key (a deep value copy), or nil.
---@param key string
---@return table|nil
function M.get_scope(key)
  local scope = scopes[key]
  if not scope then
    return nil
  end
  return vim.deepcopy(scope)
end

--- True if `generation` is still the current generation for tabpage.
---@param tabpage number
---@param generation number
---@return boolean
function M.is_current(tabpage, generation)
  local attachment = attachments[tabpage]
  return attachment ~= nil and attachment.generation == generation
end

--- Detach a tabpage while preserving its scope and last issued generation.
---@param tabpage number
function M.detach(tabpage)
  attachments[tabpage] = nil
end

--- Every attached tabpage in deterministic order (a new array).
---@return number[]
function M.attached_tabs()
  local tabs = {}
  for tabpage in pairs(attachments) do
    tabs[#tabs + 1] = tabpage
  end
  table.sort(tabs)
  return tabs
end

--- Stage a scope for the next review that opens. Consumed by the SessionOpen
--- handler so all review openers capture the right scope (the engine opens
--- sessions in a new tab, so the scope is not tab-addressed).
---@param scope table complete resolved scope
function M.set_pending_scope(scope)
  pending_scope = vim.deepcopy(scope)
end

--- Take and clear the staged scope as a deep value copy, or nil.
---@return table|nil
function M.take_pending_scope()
  local scope = pending_scope
  pending_scope = nil
  return scope and vim.deepcopy(scope) or nil
end

--- Stage a home browser handoff without consuming it on unrelated sessions.
function M.set_pending_handoff(handoff)
  pending_handoff = handoff and vim.deepcopy(handoff) or nil
end

--- Inspect the staged handoff as a value copy.
function M.get_pending_handoff()
  return pending_handoff and vim.deepcopy(pending_handoff) or nil
end

--- Consume a matching handoff after its dock has been created.
function M.take_pending_handoff()
  local handoff = pending_handoff
  pending_handoff = nil
  return handoff and vim.deepcopy(handoff) or nil
end

--- Clear only the caller's own staged handoff after its opener returns.
function M.clear_pending_handoff(expected)
  if not expected or not pending_handoff then
    pending_handoff = nil
    return
  end
  if scope_key(pending_handoff.scope) == scope_key(expected.scope)
      and pending_handoff.generation == expected.generation then
    pending_handoff = nil
  end
end

--- Remove every attachment, scope, generation, and pending opener value (tests).
function M.reset()
  attachments = {}
  scopes = {}
  generations = {}
  pending_scope = nil
  pending_handoff = nil
end

return M
