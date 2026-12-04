--- hunknotes.storage — DuckDB repository.
---
--- Resolves the DB path for a project id, bootstraps schema v3, and maps notes
--- to and from rows. One database per Git project: <project_id>.db. Only this
--- module and hunknotes.duckdb touch DuckDB. SQL NULL is decoded back to
--- absence (nil), never a sentinel value.

local duckdb = require("hunknotes.duckdb")
local model = require("hunknotes.model")

local M = {}

local SCHEMA_VERSION = "3"

local ensured = {} -- db_path -> true after successful schema creation/validation

--- One-time legacy cleanup (§3.4 of the plan) -------------------------------
---
--- The FIRST fresh v3 initialization of a project scans the data dir for
--- recognized legacy scoped files of THIS canonical project (pid prefix) and
--- asks the author once (default No) to delete them. Legacy rows are never
--- imported. Recognition is conservative: only <pid>-<kind>… filenames with a
--- .db/.db.wal suffix; the project DB <pid>.db itself, other projects' files,
--- unknown files, subdirectories, and review.nvim data are never touched.

--- Lowercase-hex-only 40-char object id. Legacy diffnotes filenames use
--- lowercase hex; matching is case-sensitive.
local function is_hex40(s)
  return type(s) == "string" and #s == 40 and s:match("^[0-9a-f]+$") ~= nil
end

local LEGACY_KINDS = { "worktree", "detached", "commit", "range", "mergebase" }

--- True when `name` is a recognized legacy scoped filename for `project_id`.
--- Recognized shapes (pid = the 12-hex project id):
---   <pid>-worktree-<anything>-<40hex>.db[.wal]
---   <pid>-detached-<40hex>.db[.wal]
---   <pid>-commit-<40hex>.db[.wal]
---   <pid>-range-<40hex>-<40hex>.db[.wal]
---   <pid>-mergebase-<40hex>-<40hex>.db[.wal]
---   <pid>-<remainder>.db[.wal] where <remainder> does not start with one of
---   the five kind words followed by "-" (earlier branch-only filenames).
---@param project_id string 12-hex project id
---@param name string file name (no directory)
---@return boolean
local function legacy_recognized(project_id, name)
  local stem = name:match("^(.+)%.db%.wal$")
  if not stem then
    stem = name:match("^(.+)%.db$")
  end
  if not stem then
    return false
  end
  local prefix = project_id .. "-"
  if stem:sub(1, #prefix) ~= prefix then
    return false
  end
  local rest = stem:sub(#prefix + 1)
  for _, kind in ipairs(LEGACY_KINDS) do
    local marker = kind .. "-"
    if rest:sub(1, #marker) == marker then
      local tail = rest:sub(#marker + 1)
      if kind == "worktree" then
        local _, oid = tail:match("^(.+)%-([0-9a-f]+)$")
        return oid ~= nil and is_hex40(oid)
      elseif kind == "detached" or kind == "commit" then
        return is_hex40(tail)
      else -- range / mergebase
        local base, tip = tail:match("^([0-9a-f]+)%-([0-9a-f]+)$")
        return base ~= nil and is_hex40(base) and is_hex40(tip)
      end
    end
  end
  for _, kind in ipairs(LEGACY_KINDS) do
    if rest:sub(1, #kind + 1) == kind .. "-" then
      return false
    end
  end
  return rest ~= ""
end

--- Recognized legacy scoped files for one project id (sorted, deterministic).
---@param project_id string
---@return string[] absolute paths
local function legacy_files(project_id)
  local base = M.base_dir()
  local listed, entries = pcall(vim.fn.readdir, base)
  if not listed then
    return {}
  end
  local files = {}
  for _, name in ipairs(entries) do
    if legacy_recognized(project_id, name) then
      files[#files + 1] = base .. "/" .. name
    end
  end
  table.sort(files)
  return files
end

--- Delete recognized legacy files. A directory in a recognized position is a
--- reported failure and is never removed. Returns true | nil, err.
---@param files string[]
---@return boolean|nil
---@return string|nil
local function delete_legacy(files)
  local failures = {}
  for _, path in ipairs(files) do
    local stat = vim.uv.fs_stat(path)
    if stat and stat.type == "directory" then
      failures[#failures + 1] = "cannot delete " .. path .. ": is a directory"
    elseif stat then
      local ok, err = os.remove(path)
      if not ok then
        failures[#failures + 1] = "cannot delete " .. path .. ": " .. tostring(err)
      end
    end
  end
  if #failures > 0 then
    return nil, table.concat(failures, "; ")
  end
  return true
end

--- One-time user-authorized legacy cleanup for the current project, run only
--- on the fresh-create branch of ensure_schema. No recognized files → no
--- prompt. Decline leaves every legacy file in place and proceeds to v3
--- creation; confirmation deletes the recognized files (no import). Deletion
--- failures are returned as errors (no v3 DB is created and nothing is
--- memoized) and are never described as a successful migration.
---@param project_id string
---@return boolean|nil
---@return string|nil
local function cleanup_legacy(project_id)
  local files = legacy_files(project_id)
  if #files == 0 then
    return true
  end
  local choice = vim.fn.confirm(
    ("Delete %d legacy diffnotes database file(s) for this project? Legacy notes are not imported."):format(#files),
    "&No\n&Yes", 1)
  if choice ~= 2 then
    return true
  end
  return delete_legacy(files)
end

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

--- One-time legacy data-directory migration ---------------------------------
---
--- The plugin's data dir moved from diffnotes/ to hunknotes/. When the env
--- override is NOT set (tests always set it) and the legacy diffnotes/ dir
--- exists while hunknotes/ does not, ask the author once per Neovim session
--- (default No) whether to move the legacy dir. Confirmation renames the
--- directory and notifies success only after the rename reports success; a
--- failure is reported at ERROR level, is never described as a successful
--- migration, and the (empty) hunknotes dir is used instead. Decline leaves
--- the legacy dir untouched and never prompts again this session. Nothing
--- outside the two directories is touched.
local legacy_dir_migration_attempted = false

local function migrate_legacy_data_dir()
  if vim.env.HUNKNOTES_DATA_DIR ~= nil then
    return
  end
  if legacy_dir_migration_attempted then
    return
  end
  legacy_dir_migration_attempted = true
  local data = vim.fn.stdpath("data")
  local legacy = data .. "/diffnotes"
  local target = data .. "/hunknotes"
  if vim.fn.isdirectory(legacy) ~= 1 or vim.fn.isdirectory(target) == 1 then
    return
  end
  local choice = vim.fn.confirm(
    "The old diffnotes data directory was found. Move it to the hunknotes data directory?",
    "&No\n&Yes", 1)
  if choice ~= 2 then
    return
  end
  local renamed = vim.fn.rename(legacy, target)
  if renamed == 0 then
    vim.notify("hunknotes: moved the diffnotes data directory to hunknotes", vim.log.levels.INFO)
    return
  end
  vim.notify(
    "hunknotes: failed to move the diffnotes data directory to hunknotes (rename returned "
      .. tostring(renamed) .. ")",
    vim.log.levels.ERROR)
end

--- Base directory for HunkNotes databases. Tests override via HUNKNOTES_DATA_DIR.
---@return string
function M.base_dir()
  migrate_legacy_data_dir()
  return vim.env.HUNKNOTES_DATA_DIR or (vim.fn.stdpath("data") .. "/hunknotes")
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
--- file is created fresh as v3 after the one-time user-authorized legacy
--- cleanup (§3.4); an existing file must already be v3 — any other version
--- (including legacy v1/v2) is reported without modification.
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
    local cleaned, cerr = cleanup_legacy(project_id)
    if not cleaned then
      return nil, cerr
    end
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
