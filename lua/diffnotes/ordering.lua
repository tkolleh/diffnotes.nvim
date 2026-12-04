--- diffnotes.ordering — deterministic note recency ordering.
---
--- Pure presentation/domain helper shared by the cache and browser. Resolved
--- state never participates: order is modified_at ?? created_at descending,
--- then id ascending. The input array and its notes are never mutated.

local M = {}

--- Total ordering for notes with unique ids in one scope.
---@param a table
---@param b table
---@return boolean
function M.note_less(a, b)
  local a_recency = a.modified_at or a.created_at or 0
  local b_recency = b.modified_at or b.created_at or 0
  if a_recency ~= b_recency then
    return a_recency > b_recency
  end
  return a.id < b.id
end

--- Return a newly ordered array containing the original note values.
---@param notes table[]
---@return table[]
function M.order_notes(notes)
  local ordered = {}
  for i, note in ipairs(notes) do
    ordered[i] = note
  end
  table.sort(ordered, M.note_less)
  return ordered
end

return M
