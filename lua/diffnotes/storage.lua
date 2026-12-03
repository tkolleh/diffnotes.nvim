--- diffnotes.storage — DuckDB repository.
---
--- Resolves the DB path for a scope key, bootstraps or migrates the schema, and
--- maps notes to and from rows. Only this module and diffnotes.duckdb touch
--- DuckDB. SQL NULL is decoded back to absence (nil), never a sentinel value.

local duckdb = require("diffnotes.duckdb")
local model = require("diffnotes.model")

local M = {}

local SCHEMA_VERSION = "2"

local ensured = {} -- db_path -> true after successful schema creation/migration/validation

local CREATE_V2 = table.concat({
  "CREATE TABLE notes (",
  "  id TEXT PRIMARY KEY,",
  "  author TEXT NOT NULL,",
  "  text TEXT NOT NULL,",
  "  target_kind TEXT NOT NULL,",
  "  path TEXT NOT NULL,",
  "  side TEXT,",
  "  start_line INTEGER,",
  "  end_line INTEGER,",
  "  created_at BIGINT NOT NULL,",
  "  modified_at BIGINT,",
  "  resolved BOOLEAN NOT NULL DEFAULT FALSE",
  ");",
  "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);",
  "INSERT INTO meta (key, value) VALUES ('schema_version', '2')",
  "ON CONFLICT (key) DO UPDATE SET value = excluded.value;",
}, "\n")

local MIGRATE_V1_TO_V2 = table.concat({
  "BEGIN TRANSACTION;",
  "ALTER TABLE notes ADD COLUMN modified_at BIGINT;",
  "ALTER TABLE notes ADD COLUMN resolved BOOLEAN NOT NULL DEFAULT FALSE;",
  "INSERT INTO meta (key, value) VALUES ('schema_version', '2')",
  "ON CONFLICT (key) DO UPDATE SET value = excluded.value;",
  "COMMIT;",
}, "\n")

--- Base directory for DiffNotes databases. Tests override via DIFFNOTES_DATA_DIR.
---@return string
function M.base_dir()
  return vim.env.DIFFNOTES_DATA_DIR or (vim.fn.stdpath("data") .. "/diffnotes")
end

--- DB file path for a scope key.
---@param scope_key string
---@return string
function M.path_for(scope_key)
  return M.base_dir() .. "/" .. scope_key .. ".db"
end

--- Read and validate the stored schema version without modifying the database.
---@param path string
---@return string|nil version
---@return string|nil error
local function schema_version(path)
  local rows, err = duckdb.query(path, "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true })
  if not rows then
    return nil, "failed to read schema version: " .. tostring(err)
  end
  if #rows == 0 then
    return nil, "missing schema version"
  end
  if #rows ~= 1 or type(rows[1]) ~= "table" or type(rows[1].value) ~= "string" or rows[1].value == "" then
    return nil, "malformed schema version"
  end
  return rows[1].value
end

--- Ensure the schema exists for a scope. Returns true | nil, err. Successful
--- creation, migration, or validation is memoized per DB path; errors retry.
---@param scope_key string
---@return boolean|nil
---@return string|nil
function M.ensure_schema(scope_key)
  local path = M.path_for(scope_key)
  if ensured[path] and vim.uv.fs_stat(path) ~= nil then
    return true
  end
  ensured[path] = nil
  vim.fn.mkdir(M.base_dir(), "p")

  if vim.uv.fs_stat(path) == nil then
    local ok, err = duckdb.exec(path, CREATE_V2)
    if not ok then
      return nil, err
    end
    ensured[path] = true
    return true
  end

  local version, err = schema_version(path)
  if not version then
    return nil, err
  end
  if version == SCHEMA_VERSION then
    ensured[path] = true
    return true
  end
  if version ~= "1" then
    return nil, "unsupported schema version: " .. version
  end

  local ok, migration_err = duckdb.exec(path, MIGRATE_V1_TO_V2)
  if not ok then
    -- A concurrent migrator may have committed v2 before this process tried
    -- the same ALTERs. Accept only a fresh read of the complete v2 version;
    -- otherwise preserve the error and do not memoize a partial migration.
    local current_version = schema_version(path)
    if current_version == SCHEMA_VERSION then
      ensured[path] = true
      return true
    end
    return nil, migration_err
  end
  ensured[path] = true
  return true
end

local function quote(s)
  return "'" .. s:gsub("'", "''") .. "'"
end

--- Render a SQL literal: NULL for nil, an unquoted integer for numbers, and a
--- single-quoted string otherwise.
local function sql_literal(v)
  if v == nil then
    return "NULL"
  end
  if type(v) == "number" then
    return tostring(v)
  end
  return quote(v)
end

local function sql_boolean(v)
  return v and "TRUE" or "FALSE"
end

local function target_columns(target)
  local side, start_line, end_line = nil, nil, nil
  if target.kind == "line" then
    side, start_line = target.side, target.line
  elseif target.kind == "range" then
    side, start_line, end_line = target.side, target.first, target.last
  end
  return side, start_line, end_line
end

local function note_to_insert(note)
  local target = note.target
  local side, start_line, end_line = target_columns(target)
  local created_at = note.created_at or os.time()
  return table.concat({
    "INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at, modified_at, resolved) VALUES (",
    quote(note.id), ", ",
    quote(note.author), ", ",
    quote(note.text), ", ",
    quote(target.kind), ", ",
    quote(target.path), ", ",
    sql_literal(side), ", ",
    sql_literal(start_line), ", ",
    sql_literal(end_line), ", ",
    tostring(created_at), ", ",
    sql_literal(note.modified_at), ", ",
    sql_boolean(note.resolved),
    ")",
  })
end

-- DuckDB emits SQL NULL as JSON null, which vim.json.decode maps to vim.NIL.
local function to_nil(v)
  if v == vim.NIL then
    return nil
  end
  return v
end

local function row_to_note(row)
  local target
  local kind = row.target_kind
  if kind == "file" then
    target = model.target_file(row.path)
  elseif kind == "line" then
    target = model.target_line(row.path, to_nil(row.side), to_nil(row.start_line))
  else
    target = model.target_range(row.path, to_nil(row.side), to_nil(row.start_line), to_nil(row.end_line))
  end
  return {
    id = row.id,
    author = row.author,
    text = row.text,
    target = target,
    created_at = to_nil(row.created_at),
    modified_at = to_nil(row.modified_at),
    resolved = row.resolved == true,
  }
end

--- Execute one scoped write after schema validation.
---@param scope_key string
---@param sql string
---@return boolean|nil
---@return string|nil
local function execute(scope_key, sql)
  local ok, err = M.ensure_schema(scope_key)
  if not ok then
    return nil, err
  end
  return duckdb.exec(M.path_for(scope_key), sql)
end

--- Insert a note. Returns true | nil, err.
---@param scope_key string
---@param note table
---@return boolean|nil
---@return string|nil
function M.insert(scope_key, note)
  return execute(scope_key, note_to_insert(note))
end

--- Update only the body and modification time of an existing note.
---@param scope_key string
---@param note table ({ id, text, modified_at })
---@return boolean|nil
---@return string|nil
function M.update(scope_key, note)
  local sql = table.concat({
    "UPDATE notes SET text = ", quote(note.text),
    ", modified_at = ", sql_literal(note.modified_at),
    " WHERE id = ", quote(note.id),
  })
  return execute(scope_key, sql)
end

--- Delete one note by stable id.
---@param scope_key string
---@param note_id string
---@return boolean|nil
---@return string|nil
function M.delete(scope_key, note_id)
  return execute(scope_key, "DELETE FROM notes WHERE id = " .. quote(note_id))
end

--- Set one note's resolved flag and modification time.
---@param scope_key string
---@param note_id string
---@param resolved boolean
---@param modified_at number
---@return boolean|nil
---@return string|nil
function M.resolve(scope_key, note_id, resolved, modified_at)
  local sql = table.concat({
    "UPDATE notes SET resolved = ", sql_boolean(resolved),
    ", modified_at = ", sql_literal(modified_at),
    " WHERE id = ", quote(note_id),
  })
  return execute(scope_key, sql)
end

--- All notes for a scope in deterministic recency order. A fresh scope is empty;
--- an unsupported or unreadable store returns nil, err rather than an empty list.
---@param scope_key string
---@return table[]|nil
---@return string|nil
function M.select_all(scope_key)
  local ok, err = M.ensure_schema(scope_key)
  if not ok then
    return nil, err
  end
  local rows, qerr = duckdb.query(M.path_for(scope_key),
    "SELECT id, author, text, target_kind, path, side, start_line, end_line, created_at, modified_at, resolved FROM notes ORDER BY COALESCE(modified_at, created_at) DESC, id ASC",
    { readonly = true })
  if not rows then
    return nil, qerr
  end
  local notes = {}
  for _, row in ipairs(rows) do
    notes[#notes + 1] = row_to_note(row)
  end
  return notes
end

--- Delete the DB file for a scope (explicit reset). Returns true | nil, err.
---@param scope_key string
---@return boolean|nil
---@return string|nil
function M.clear(scope_key)
  local path = M.path_for(scope_key)
  ensured[path] = nil
  if vim.uv.fs_stat(path) == nil then
    return true
  end
  local ok, err = os.remove(path)
  if not ok then
    return nil, err
  end
  return true
end

--- True if the scope has a DB file (for tests).
---@param scope_key string
---@return boolean
function M.exists(scope_key)
  return vim.uv.fs_stat(M.path_for(scope_key)) ~= nil
end

return M
