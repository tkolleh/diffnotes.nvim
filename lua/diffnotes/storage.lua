--- diffnotes.storage — DuckDB repository.
---
--- Resolves the DB path for a project id, bootstraps schema v3, and maps notes
--- to and from rows. One database per Git project: <project_id>.db. Only this
--- module and diffnotes.duckdb touch DuckDB. SQL NULL is decoded back to
--- absence (nil), never a sentinel value.

local duckdb = require("diffnotes.duckdb")
local model = require("diffnotes.model")

local M = {}

local SCHEMA_VERSION = "3"

local ensured = {} -- db_path -> true after successful schema creation/validation

-- Fresh creation only: there is no upgrade path from legacy scoped files
-- (they are deleted by the one-time authorized cleanup, never migrated).
local CREATE_V3 = table.concat({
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
  "  resolved BOOLEAN NOT NULL DEFAULT FALSE,",
  "  branch_name TEXT,",
  "  commit_oid TEXT,",
  "  commit_sha TEXT,",
  "  CHECK (",
  "    (target_kind = 'file' AND side IS NULL AND start_line IS NULL AND end_line IS NULL)",
  "    OR (target_kind = 'line' AND side IN ('left','right')",
  "        AND start_line IS NOT NULL AND start_line >= 1 AND end_line IS NULL)",
  "    OR (target_kind = 'range' AND side IN ('left','right')",
  "        AND start_line IS NOT NULL AND start_line >= 1",
  "        AND end_line IS NOT NULL AND end_line >= start_line)",
  "  ),",
  "  CHECK (modified_at IS NULL OR modified_at >= created_at)",
  ");",
  "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);",
  "INSERT INTO meta (key, value) VALUES ('schema_version', '3')",
  "ON CONFLICT (key) DO UPDATE SET value = excluded.value;",
}, "\n")

--- Base directory for DiffNotes databases. Tests override via DIFFNOTES_DATA_DIR.
---@return string
function M.base_dir()
  return vim.env.DIFFNOTES_DATA_DIR or (vim.fn.stdpath("data") .. "/diffnotes")
end

--- DB file path for a project id.
---@param project_id string
---@return string
function M.path_for(project_id)
  return M.base_dir() .. "/" .. project_id .. ".db"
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

--- Ensure the schema exists for a project. Returns true | nil, err. Successful
--- creation or validation is memoized per DB path; errors retry. A missing
--- file is created fresh as v3; an existing file must already be v3 — any
--- other version (including legacy v1/v2) is reported without modification.
---@param project_id string
---@return boolean|nil
---@return string|nil
function M.ensure_schema(project_id)
  local path = M.path_for(project_id)
  if ensured[path] and vim.uv.fs_stat(path) ~= nil then
    return true
  end
  ensured[path] = nil
  vim.fn.mkdir(M.base_dir(), "p")

  if vim.uv.fs_stat(path) == nil then
    local ok, err = duckdb.exec(path, CREATE_V3)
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
  return nil, "unsupported schema version: " .. version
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
    "INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at, modified_at, resolved, branch_name, commit_oid, commit_sha) VALUES (",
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
    sql_boolean(note.resolved), ", ",
    sql_literal(note.branch_name), ", ",
    sql_literal(note.commit_oid), ", ",
    sql_literal(note.commit_sha),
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
    branch_name = to_nil(row.branch_name),
    commit_oid = to_nil(row.commit_oid),
    commit_sha = to_nil(row.commit_sha),
  }
end

--- Execute one project write after schema validation.
---@param project_id string
---@param sql string
---@return boolean|nil
---@return string|nil
local function execute(project_id, sql)
  local ok, err = M.ensure_schema(project_id)
  if not ok then
    return nil, err
  end
  return duckdb.exec(M.path_for(project_id), sql)
end

--- Insert a note. Returns true | nil, err.
---@param project_id string
---@param note table
---@return boolean|nil
---@return string|nil
function M.insert(project_id, note)
  return execute(project_id, note_to_insert(note))
end

--- Update only the body and modification time of an existing note. Origin
--- columns are never touched: origin is preserved on edit by construction.
---@param project_id string
---@param note table ({ id, text, modified_at })
---@return boolean|nil
---@return string|nil
function M.update(project_id, note)
  local sql = table.concat({
    "UPDATE notes SET text = ", quote(note.text),
    ", modified_at = ", sql_literal(note.modified_at),
    " WHERE id = ", quote(note.id),
  })
  return execute(project_id, sql)
end

--- Delete one note by stable id.
---@param project_id string
---@param note_id string
---@return boolean|nil
---@return string|nil
function M.delete(project_id, note_id)
  return execute(project_id, "DELETE FROM notes WHERE id = " .. quote(note_id))
end

--- Set one note's resolved flag and modification time. Origin columns are
--- never touched: origin is preserved on resolve by construction.
---@param project_id string
---@param note_id string
---@param resolved boolean
---@param modified_at number
---@return boolean|nil
---@return string|nil
function M.resolve(project_id, note_id, resolved, modified_at)
  local sql = table.concat({
    "UPDATE notes SET resolved = ", sql_boolean(resolved),
    ", modified_at = ", sql_literal(modified_at),
    " WHERE id = ", quote(note_id),
  })
  return execute(project_id, sql)
end

--- All notes for a project in deterministic recency order. A fresh project is
--- empty; an unsupported or unreadable store returns nil, err rather than an
--- empty list.
---@param project_id string
---@return table[]|nil
---@return string|nil
function M.select_all(project_id)
  local ok, err = M.ensure_schema(project_id)
  if not ok then
    return nil, err
  end
  local rows, qerr = duckdb.query(M.path_for(project_id),
    "SELECT id, author, text, target_kind, path, side, start_line, end_line, created_at, modified_at, resolved, branch_name, commit_oid, commit_sha FROM notes ORDER BY COALESCE(modified_at, created_at) DESC, id ASC",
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

--- Delete the project database and its recognized WAL sidecar (explicit
--- project-wide reset). The sidecar is removed first so any failure preserves
--- the database itself. An already-absent file is success. Returns
--- true | nil, err.
---@param project_id string
---@return boolean|nil
---@return string|nil
function M.clear(project_id)
  local path = M.path_for(project_id)
  local wal = path .. ".wal"
  ensured[path] = nil
  if vim.uv.fs_stat(wal) ~= nil then
    local ok, err = os.remove(wal)
    if not ok then
      return nil, err
    end
  end
  if vim.uv.fs_stat(path) == nil then
    return true
  end
  local ok, err = os.remove(path)
  if not ok then
    return nil, err
  end
  return true
end

--- True if the project has a DB file (for tests).
---@param project_id string
---@return boolean
function M.exists(project_id)
  return vim.uv.fs_stat(M.path_for(project_id)) ~= nil
end

return M
