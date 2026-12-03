--- diffnotes.store — in-memory note cache, persisted through diffnotes.storage.
---
--- The cache is the synchronous read path for the UI. Every visible mutation
--- follows its successful durable write and publishes deep value copies. Only
--- an explicit clear_scope deletes a database.

local ordering = require("diffnotes.ordering")
local storage = require("diffnotes.storage")

local M = {}

local cache = {} -- scope_key -> note[] in recency order

local function copy(value)
  return vim.deepcopy(value)
end

--- Own and normalize a note without mutating its caller.
---@param scope_key string
---@param note table
---@return table
local function owned_note(scope_key, note)
  local owned = copy(note)
  owned.scope = scope_key
  owned.created_at = owned.created_at or os.time()
  owned.resolved = owned.resolved == true
  return owned
end

---@param note table
---@return string|nil error
local function validate_modified_at(note)
  if type(note.created_at) ~= "number" then
    return "created_at must be a number"
  end
  if note.modified_at ~= nil and type(note.modified_at) ~= "number" then
    return "modified_at must be a number"
  end
  if note.modified_at ~= nil and note.modified_at < note.created_at then
    return "modified_at cannot precede created_at"
  end
  return nil
end

---@param scope_key string
---@param note_id string
---@return table|nil note
---@return number|nil index
local function find_note(scope_key, note_id)
  for index, note in ipairs(cache[scope_key] or {}) do
    if note.id == note_id then
      return note, index
    end
  end
  return nil, nil
end

---@param scope_key string
---@param list table[]
---@return table[] sorted internal list
local function commit_list(scope_key, list)
  cache[scope_key] = ordering.order_notes(list)
  return cache[scope_key]
end

--- Load a scope's notes from storage into the cache. A failure preserves the
--- previous visible value. Returns independent notes | nil, err.
---@param scope_key string
---@return table[]|nil
---@return string|nil
function M.load(scope_key)
  local notes, err = storage.select_all(scope_key)
  if not notes then
    return nil, err
  end
  local owned = {}
  for index, note in ipairs(notes) do
    owned[index] = owned_note(scope_key, note)
  end
  commit_list(scope_key, owned)
  return M.for_scope(scope_key)
end

--- Add a note to a scope, persisting it before publishing it to the cache.
---@param scope_key string
---@param note table
---@return table|nil note
---@return string|nil error
function M.add(scope_key, note)
  local owned = owned_note(scope_key, note)
  local validation_err = validate_modified_at(owned)
  if validation_err then
    return nil, validation_err
  end
  if find_note(scope_key, owned.id) then
    return nil, "note already exists: " .. owned.id
  end

  local ok, err = storage.insert(scope_key, owned)
  if not ok then
    return nil, err
  end
  local list = {}
  for index, cached in ipairs(cache[scope_key] or {}) do
    list[index] = cached
  end
  list[#list + 1] = owned
  commit_list(scope_key, list)
  return copy(owned)
end

--- Update only a cached note's body and modification time. Identity, scope,
--- author, target, creation time, and resolved state are immutable on this path.
---@param scope_key string
---@param note table ({ id, text, modified_at? })
---@return table|nil updated note
---@return string|nil error
function M.update(scope_key, note)
  local existing, index = find_note(scope_key, note.id)
  if not existing then
    return nil, "note not found: " .. tostring(note.id)
  end
  local updated = copy(existing)
  updated.text = note.text
  updated.modified_at = note.modified_at or os.time()
  local validation_err = validate_modified_at(updated)
  if validation_err then
    return nil, validation_err
  end

  local ok, err = storage.update(scope_key, updated)
  if not ok then
    return nil, err
  end
  local list = {}
  for i, cached in ipairs(cache[scope_key]) do
    list[i] = i == index and updated or cached
  end
  commit_list(scope_key, list)
  return copy(updated)
end

--- Delete one cached note after its durable delete succeeds.
---@param scope_key string
---@param note_id string
---@return boolean|nil
---@return string|nil
function M.delete(scope_key, note_id)
  local _, index = find_note(scope_key, note_id)
  if not index then
    return nil, "note not found: " .. tostring(note_id)
  end
  local ok, err = storage.delete(scope_key, note_id)
  if not ok then
    return nil, err
  end
  local list = {}
  for i, cached in ipairs(cache[scope_key]) do
    if i ~= index then
      list[#list + 1] = cached
    end
  end
  commit_list(scope_key, list)
  return true
end

--- Set one cached note's resolved flag and modification time after persistence.
---@param scope_key string
---@param note_id string
---@param resolved boolean
---@param modified_at number|nil defaults to os.time()
---@return table|nil updated note
---@return string|nil error
function M.resolve(scope_key, note_id, resolved, modified_at)
  local existing, index = find_note(scope_key, note_id)
  if not existing then
    return nil, "note not found: " .. tostring(note_id)
  end
  local updated = copy(existing)
  updated.resolved = resolved == true
  updated.modified_at = modified_at or os.time()
  local validation_err = validate_modified_at(updated)
  if validation_err then
    return nil, validation_err
  end

  local ok, err = storage.resolve(scope_key, note_id, updated.resolved, updated.modified_at)
  if not ok then
    return nil, err
  end
  local list = {}
  for i, cached in ipairs(cache[scope_key]) do
    list[i] = i == index and updated or cached
  end
  commit_list(scope_key, list)
  return copy(updated)
end

--- Cached notes for a scope as deep value copies, or {} when not loaded.
---@param scope_key string
---@return table[]
function M.for_scope(scope_key)
  return copy(cache[scope_key] or {})
end

--- All cached notes across scopes as deep value copies. Scopes are visited in
--- ascending key order; each scope retains its deterministic recency order.
---@return table[]
function M.all()
  local keys = {}
  for scope_key in pairs(cache) do
    keys[#keys + 1] = scope_key
  end
  table.sort(keys)

  local out = {}
  for _, scope_key in ipairs(keys) do
    for _, note in ipairs(cache[scope_key]) do
      out[#out + 1] = copy(note)
    end
  end
  return out
end

---@param scope_key string
---@return number
function M.count(scope_key)
  return #(cache[scope_key] or {})
end

--- Delete a scope's database, then drop its cache only after deletion succeeds.
---@param scope_key string
---@return boolean|nil
---@return string|nil
function M.clear_scope(scope_key)
  local ok, err = storage.clear(scope_key)
  if not ok then
    return nil, err
  end
  cache[scope_key] = nil
  return true
end

--- Remove all cached notes (tests; does not delete databases).
function M.reset()
  cache = {}
end

return M
