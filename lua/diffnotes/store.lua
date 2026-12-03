--- diffnotes.store — in-memory note cache, persisted through diffnotes.storage.
---
--- The cache is the read path for the UI; every add also writes to DuckDB so
--- notes survive a restart. Only an explicit clear_scope deletes a database.

local storage = require("diffnotes.storage")

local M = {}

local cache = {} -- scope_key -> note[]

--- Load a scope's notes from storage into the cache. Returns note[] | nil, err.
---@param scope_key string
---@return table[]|nil
---@return string|nil
function M.load(scope_key)
  local notes, err = storage.select_all(scope_key)
  if not notes then
    return nil, err
  end
  for _, note in ipairs(notes) do
    note.scope = scope_key
  end
  cache[scope_key] = notes
  return vim.deepcopy(notes)
end

--- Add a note to a scope, persisting it. Returns note | nil, err.
---@param scope_key string
---@param note table
---@return table|nil
---@return string|nil
function M.add(scope_key, note)
  local stored = vim.deepcopy(note)
  stored.scope = scope_key
  local ok, err = storage.insert(scope_key, stored)
  if not ok then
    return nil, err
  end
  local list = cache[scope_key] or {}
  list[#list + 1] = stored
  cache[scope_key] = list
  return vim.deepcopy(stored)
end

--- Cached notes for a scope (a new array), or {} when not loaded.
---@param scope_key string
---@return table[]
function M.for_scope(scope_key)
  local list = cache[scope_key] or {}
  local out = {}
  for i = 1, #list do
    out[i] = vim.deepcopy(list[i])
  end
  return out
end

--- All cached notes across scopes (a new array).
---@return table[]
function M.all()
  local out = {}
  for _, list in pairs(cache) do
    for _, note in ipairs(list) do
      out[#out + 1] = note
    end
  end
  return out
end

---@param scope_key string
---@return number
function M.count(scope_key)
  return #(cache[scope_key] or {})
end

--- Drop a scope's cache and delete its database. Returns true | nil, err.
---@param scope_key string
---@return boolean|nil
---@return string|nil
function M.clear_scope(scope_key)
  cache[scope_key] = nil
  return storage.clear(scope_key)
end

--- Remove all cached notes (tests; does not delete databases).
function M.reset()
  cache = {}
end

return M
