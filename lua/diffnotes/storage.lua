--- diffnotes.storage — DuckDB repository.
---
--- Resolves the DB path for a scope key, bootstraps the schema, and maps notes
--- to and from rows. Only this module and diffnotes.duckdb touch DuckDB. SQL
--- NULL is decoded back to absence (nil), never a sentinel value.

local duckdb = require("diffnotes.duckdb")
local model = require("diffnotes.model")

local M = {}

local SCHEMA_VERSION = "1"

local ensured = {} -- db_path -> true after successful schema creation/validation

local SCHEMA = table.concat({
  "CREATE TABLE IF NOT EXISTS notes (",
  "  id TEXT PRIMARY KEY,",
  "  author TEXT NOT NULL,",
  "  text TEXT NOT NULL,",
  "  target_kind TEXT NOT NULL,",
  "  path TEXT NOT NULL,",
  "  side TEXT,",
  "  start_line INTEGER,",
  "  end_line INTEGER,",
  "  created_at INTEGER NOT NULL",
  ");",
  "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);",
  "INSERT INTO meta (key, value) VALUES ('schema_version', '"
    .. SCHEMA_VERSION .. "') ON CONFLICT (key) DO NOTHING;",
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

--- Ensure the schema exists for a scope. Returns true | nil, err. Successful
--- validation is memoized per DB path; errors and missing files always retry.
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
  if vim.uv.fs_stat(path) ~= nil then
    -- Existing database: reject an unsupported (newer) schema without touching it.
    local rows = duckdb.query(path, "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true })
    if rows and rows[1] and rows[1].value ~= nil and rows[1].value ~= SCHEMA_VERSION then
      return nil, "unsupported schema version: " .. tostring(rows[1].value)
    end
  end
  local ok, err = duckdb.exec(path, SCHEMA)
  if not ok then
    return nil, err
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

local function note_to_insert(note)
  local t = note.target
  local side, start_line, end_line = nil, nil, nil
  if t.kind == "line" then
    side, start_line = t.side, t.line
  elseif t.kind == "range" then
    side, start_line, end_line = t.side, t.first, t.last
  end
  local created_at = note.created_at or os.time()
  return table.concat({
    "INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at) VALUES (",
    quote(note.id), ", ",
    quote(note.author), ", ",
    quote(note.text), ", ",
    quote(t.kind), ", ",
    quote(t.path), ", ",
    sql_literal(side), ", ",
    sql_literal(start_line), ", ",
    sql_literal(end_line), ", ",
    tostring(created_at),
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
  }
end

--- Insert a note. Returns true | nil, err.
---@param scope_key string
---@param note table
---@return boolean|nil
---@return string|nil
function M.insert(scope_key, note)
  local ok, err = M.ensure_schema(scope_key)
  if not ok then
    return nil, err
  end
  return duckdb.exec(M.path_for(scope_key), note_to_insert(note))
end

--- All notes for a scope (ensures the schema first, so a fresh scope is empty
--- rather than an error). Returns note[] | nil, err.
---@param scope_key string
---@return table[]|nil
---@return string|nil
function M.select_all(scope_key)
  local ok, err = M.ensure_schema(scope_key)
  if not ok then
    return nil, err
  end
  local rows, qerr = duckdb.query(M.path_for(scope_key),
    "SELECT id, author, text, target_kind, path, side, start_line, end_line, created_at FROM notes ORDER BY created_at, id",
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
