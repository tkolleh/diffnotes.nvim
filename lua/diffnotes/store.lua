--- diffnotes.store — in-memory note store keyed by a storage scope.
---
--- The store is an effect boundary: it holds mutable state (the notes) but
--- exposes only value-returning getters. This order (order 2) is in-memory
--- only; a later order swaps the backend for DuckDB behind the same surface,
--- so the interface stays small and scope-keyed.
---
--- Notes are stored as given; callers treat them as immutable values and the
--- store never mutates a note object. A "note" has shape
--- { id, author, text, target } (see diffnotes.model).

local M = {}

---@type table<string, table[]> scope name -> notes in insertion order
local scopes = {}

---@type string[] scope names in first-seen order, for deterministic iteration
local scope_order = {}

--- Remove every note from every scope.
---@return nil
function M.reset()
  scopes = {}
  scope_order = {}
end

--- Append `note` to `scope` (insertion order preserved). Returns the note.
---@param scope string
---@param note table
---@return table note
function M.add(scope, note)
  local list = scopes[scope]
  if list == nil then
    list = {}
    scopes[scope] = list
    scope_order[#scope_order + 1] = scope
  end
  list[#list + 1] = note
  return note
end

--- A NEW array of the notes in `scope`, in insertion order. No dedup: two
--- notes at the same location both appear.
---@param scope string
---@return table[] notes
function M.for_scope(scope)
  local list = scopes[scope]
  if list == nil then
    return {}
  end
  local out = {}
  for i = 1, #list do
    out[i] = list[i]
  end
  return out
end

--- A NEW array of every note across all scopes.
---@return table[] notes
function M.all()
  local out = {}
  for _, scope in ipairs(scope_order) do
    local list = scopes[scope]
    if list ~= nil then
      for i = 1, #list do
        out[#out + 1] = list[i]
      end
    end
  end
  return out
end

--- Number of notes in `scope`.
---@param scope string
---@return number
function M.count(scope)
  local list = scopes[scope]
  if list == nil then
    return 0
  end
  return #list
end

--- Drop all notes for `scope`; returns true if any were removed.
---@param scope string
---@return boolean
function M.clear_scope(scope)
  local list = scopes[scope]
  if list == nil or #list == 0 then
    return false
  end
  scopes[scope] = nil
  for i = #scope_order, 1, -1 do
    if scope_order[i] == scope then
      table.remove(scope_order, i)
    end
  end
  return true
end

return M
