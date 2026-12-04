--- hunknotes.store — in-memory note cache, persisted through hunknotes.storage.
---
--- The cache is the synchronous read path for the UI. Every visible mutation
--- follows its successful durable write and publishes deep value copies. Only
--- an explicit clear_project deletes a database.

local ordering = require("hunknotes.ordering")
local storage = require("hunknotes.storage")

local M = {}

local cache = {} -- project_id -> note[] in recency order

local function copy(value)
  return vim.deepcopy(value)
end

--- Own and normalize a note without mutating its caller.
---@param project_id string
---@param note table
---@return table
local function owned_note(project_id, note)
  local owned = copy(note)
  owned.scope = project_id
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

--- Origin fields are informational strings or absent; they never key storage.
---@param note table
---@return string|nil error
local function validate_origin(note)
  for _, field in ipairs({ "branch_name", "commit_oid", "commit_sha" }) do
    local value = note[field]
    if value ~= nil and type(value) ~= "string" then
      return field .. " must be a string or nil"
    end
  end
  return nil
end

---@param project_id string
---@param note_id string
---@return table|nil note
---@return number|nil index
local function find_note(project_id, note_id)
  for index, note in ipairs(cache[project_id] or {}) do
    if note.id == note_id then
      return note, index
    end
  end
  return nil, nil
end

---@param project_id string
---@param list table[]
---@return table[] sorted internal list
local function commit_list(project_id, list)
  cache[project_id] = ordering.order_notes(list)
  return cache[project_id]
end

--- Load a project's notes from storage into the cache. A failure preserves the
--- previous visible value. Returns independent notes | nil, err.
---@param project_id string
---@return table[]|nil
---@return string|nil
function M.load(project_id)
  local notes, err = storage.select_all(project_id)
  if not notes then
    return nil, err
  end
  local owned = {}
  for index, note in ipairs(notes) do
    owned[index] = owned_note(project_id, note)
  end
  commit_list(project_id, owned)
  return M.for_project(project_id)
end

--- Add a note to a project, persisting it before publishing it to the cache.
---@param project_id string
---@param note table
---@return table|nil note
---@return string|nil error
function M.add(project_id, note)
  local owned = owned_note(project_id, note)
  local validation_err = validate_modified_at(owned) or validate_origin(owned)
  if validation_err then
    return nil, validation_err
  end
  if find_note(project_id, owned.id) then
    return nil, "note already exists: " .. owned.id
  end

  local ok, err = storage.insert(project_id, owned)
  if not ok then
    return nil, err
  end
  local list = {}
  for index, cached in ipairs(cache[project_id] or {}) do
    list[index] = cached
  end
  list[#list + 1] = owned
  commit_list(project_id, list)
  return copy(owned)
end

--- Update only a cached note's body and modification time. Identity, project,
--- author, target, creation time, origin, and resolved state are immutable on
--- this path.
---@param project_id string
---@param note table ({ id, text, modified_at? })
---@return table|nil updated note
---@return string|nil error
function M.update(project_id, note)
  local existing, index = find_note(project_id, note.id)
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

  local ok, err = storage.update(project_id, updated)
  if not ok then
    return nil, err
  end
  local list = {}
  for i, cached in ipairs(cache[project_id]) do
    list[i] = i == index and updated or cached
  end
  commit_list(project_id, list)
  return copy(updated)
end

--- Delete one cached note after its durable delete succeeds.
---@param project_id string
---@param note_id string
---@return boolean|nil
---@return string|nil
function M.delete(project_id, note_id)
  local _, index = find_note(project_id, note_id)
  if not index then
    return nil, "note not found: " .. tostring(note_id)
  end
  local ok, err = storage.delete(project_id, note_id)
  if not ok then
    return nil, err
  end
  local list = {}
  for i, cached in ipairs(cache[project_id]) do
    if i ~= index then
      list[#list + 1] = cached
    end
  end
  commit_list(project_id, list)
  return true
end

--- Set one cached note's resolved flag and modification time after persistence.
--- Origin is preserved (never touched by this path).
---@param project_id string
---@param note_id string
---@param resolved boolean
---@param modified_at number|nil defaults to os.time()
---@return table|nil updated note
---@return string|nil error
function M.resolve(project_id, note_id, resolved, modified_at)
  local existing, index = find_note(project_id, note_id)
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

  local ok, err = storage.resolve(project_id, note_id, updated.resolved, updated.modified_at)
  if not ok then
    return nil, err
  end
  local list = {}
  for i, cached in ipairs(cache[project_id]) do
    list[i] = i == index and updated or cached
  end
  commit_list(project_id, list)
  return copy(updated)
end

--- Cached notes for a project as deep value copies, or {} when not loaded.
---@param project_id string
---@return table[]
function M.for_project(project_id)
  return copy(cache[project_id] or {})
end

--- All cached notes across projects as deep value copies. Projects are visited
--- in ascending key order; each project retains its deterministic recency order.
---@return table[]
function M.all()
  local keys = {}
  for project_id in pairs(cache) do
    keys[#keys + 1] = project_id
  end
  table.sort(keys)

  local out = {}
  for _, project_id in ipairs(keys) do
    for _, note in ipairs(cache[project_id]) do
      out[#out + 1] = copy(note)
    end
  end
  return out
end

---@param project_id string
---@return number
function M.count(project_id)
  return #(cache[project_id] or {})
end

--- Delete a project's database, then drop its cache only after deletion
--- succeeds.
---@param project_id string
---@return boolean|nil
---@return string|nil
function M.clear_project(project_id)
  local ok, err = storage.clear(project_id)
  if not ok then
    return nil, err
  end
  cache[project_id] = nil
  return true
end

--- Remove all cached notes (tests; does not delete databases).
function M.reset()
  cache = {}
end

return M
