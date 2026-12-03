local storage = require("diffnotes.storage")
local model = require("diffnotes.model")
local duckdb = require("diffnotes.duckdb")

local CREATE_V1 = table.concat({
  "CREATE TABLE notes (",
  "id TEXT PRIMARY KEY, author TEXT NOT NULL, text TEXT NOT NULL,",
  "target_kind TEXT NOT NULL, path TEXT NOT NULL, side TEXT,",
  "start_line INTEGER, end_line INTEGER, created_at INTEGER NOT NULL);",
  "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);",
  "INSERT INTO meta (key, value) VALUES ('schema_version', '1');",
}, "\n")

local function read_bytes(path)
  local file = assert(io.open(path, "rb"))
  local bytes = file:read("*a")
  file:close()
  return bytes
end

local function note(id, created_at)
  return {
    id = id,
    author = "alice",
    text = "note " .. id,
    target = model.target_line("a.txt", "left", 2),
    created_at = created_at,
  }
end

local function create_v1(scope_key)
  local path = storage.path_for(scope_key)
  assert(duckdb.exec(path, CREATE_V1))
  assert(duckdb.exec(path, table.concat({
    "INSERT INTO notes VALUES ('legacy', 'alice', 'legacy text', 'line', 'a.txt', 'left', 2, NULL, 12345)",
  })))
  return path
end

describe("diffnotes.storage schema v2", function()
  local original_exec
  local original_query

  before_each(function()
    original_exec = duckdb.exec
    original_query = duckdb.query
    for _, scope_key in ipairs({ "v2", "migration", "reject", "missing", "malformed", "query-error", "corrupt" }) do
      storage.clear(scope_key)
    end
  end)

  after_each(function()
    duckdb.exec = original_exec
    duckdb.query = original_query
  end)

  it("creates fresh v2 storage and roundtrips timestamps and resolved booleans", function()
    local unresolved = note("old", 12345)
    local resolved = note("new", 12345)
    resolved.modified_at = 12350
    resolved.resolved = true
    assert.is_true(storage.insert("v2", unresolved))
    assert.is_true(storage.insert("v2", resolved))

    local notes = assert(storage.select_all("v2"))
    assert.are.same({ "new", "old" }, vim.tbl_map(function(n)
      return n.id
    end, notes))
    assert.are.same(12345, notes[1].created_at)
    assert.are.same(12350, notes[1].modified_at)
    assert.is_true(notes[1].resolved)
    assert.are.same(12345, notes[2].created_at)
    assert.is_nil(notes[2].modified_at)
    assert.is_false(notes[2].resolved)

    local rows = assert(original_query(storage.path_for("v2"),
      "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true }))
    assert.are.same("2", rows[1].value)
  end)

  it("selects recency descending with id ascending and no resolved sink", function()
    local older = note("b", 100)
    local tied_a = note("a", 200)
    tied_a.resolved = true
    local tied_c = note("c", 200)
    local modified = note("d", 150)
    modified.modified_at = 300
    for _, value in ipairs({ older, tied_c, modified, tied_a }) do
      assert.is_true(storage.insert("v2", value))
    end

    local notes = assert(storage.select_all("v2"))
    assert.are.same({ "d", "a", "c", "b" }, vim.tbl_map(function(n)
      return n.id
    end, notes))
  end)

  it("migrates a real v1 file transactionally without losing its note", function()
    local path = create_v1("migration")
    package.loaded["diffnotes.storage"] = nil
    storage = require("diffnotes.storage")

    local notes, err = storage.select_all("migration")
    assert.is_nil(err)
    assert.are.same(1, #notes)
    assert.are.same("legacy", notes[1].id)
    assert.are.same("alice", notes[1].author)
    assert.are.same("legacy text", notes[1].text)
    assert.are.same(model.target_line("a.txt", "left", 2), notes[1].target)
    assert.are.same(12345, notes[1].created_at)
    assert.is_nil(notes[1].modified_at)
    assert.is_false(notes[1].resolved)

    local version = assert(original_query(path, "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true }))
    assert.are.same("2", version[1].value)
    local columns = assert(original_query(path, "PRAGMA table_info(notes)", { readonly = true }))
    local by_name = {}
    for _, column in ipairs(columns) do
      by_name[column.name] = column
    end
    assert.are.same("BIGINT", by_name.modified_at.type)
    assert.is_false(by_name.modified_at.notnull)
    assert.are.same("BOOLEAN", by_name.resolved.type)
    assert.is_true(by_name.resolved.notnull)
    assert.are.same("false", by_name.resolved.dflt_value)

    assert.is_true(storage.insert("migration", note("after", 12360)))
    assert.are.same(2, #storage.select_all("migration"))
  end)

  it("allows a second migrator that read v1 before the first completed", function()
    local path = create_v1("migration")
    package.loaded["diffnotes.storage"] = nil
    local first = require("diffnotes.storage")
    package.loaded["diffnotes.storage"] = nil
    local second = require("diffnotes.storage")
    storage = second

    local stale_reads = 0
    duckdb.query = function(db_path, sql, opts)
      if sql:find("schema_version", 1, true) and stale_reads < 2 then
        stale_reads = stale_reads + 1
        return { { value = "1" } }
      end
      return original_query(db_path, sql, opts)
    end
    assert.is_true(first.ensure_schema("migration"))
    assert.is_true(second.ensure_schema("migration"))
    duckdb.query = original_query

    local version = assert(original_query(path, "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true }))
    assert.are.same("2", version[1].value)
    assert.are.same("legacy", second.select_all("migration")[1].id)
  end)

  it("rejects unknown and newer versions byte-for-byte without writes", function()
    for index, version in ipairs({ "0", "3", "garbage" }) do
      local scope_key = "reject" .. index
      storage.clear(scope_key)
      local path = create_v1(scope_key)
      assert(duckdb.exec(path, "UPDATE meta SET value = '" .. version .. "' WHERE key = 'schema_version'"))
      local before = read_bytes(path)

      local ok, err = storage.insert(scope_key, note("no-write", 20000))
      assert.is_nil(ok)
      assert.matches("unsupported schema version: " .. version, err)
      assert.are.same(before, read_bytes(path))
      assert.is_true(storage.exists(scope_key))
    end
  end)

  it("rejects missing and malformed versions without resetting the file", function()
    local missing_path = create_v1("missing")
    assert(duckdb.exec(missing_path, "DELETE FROM meta WHERE key = 'schema_version'"))
    local missing_before = read_bytes(missing_path)
    local missing, missing_err = storage.select_all("missing")
    assert.is_nil(missing)
    assert.matches("missing schema version", missing_err)
    assert.are.same(missing_before, read_bytes(missing_path))

    local malformed_path = create_v1("malformed")
    assert(duckdb.exec(malformed_path, "UPDATE meta SET value = '' WHERE key = 'schema_version'"))
    local malformed_before = read_bytes(malformed_path)
    local malformed, malformed_err = storage.select_all("malformed")
    assert.is_nil(malformed)
    assert.matches("malformed schema version", malformed_err)
    assert.are.same(malformed_before, read_bytes(malformed_path))
  end)

  it("does not write or memoize after a schema-version query failure", function()
    local path = create_v1("query-error")
    local before = read_bytes(path)
    local exec_calls = 0
    duckdb.exec = function(...)
      exec_calls = exec_calls + 1
      return original_exec(...)
    end
    duckdb.query = function()
      return nil, "injected schema read failure"
    end

    local ok, err = storage.ensure_schema("query-error")
    assert.is_nil(ok)
    assert.matches("injected schema read failure", err)
    assert.are.same(0, exec_calls)
    assert.are.same(before, read_bytes(path))

    duckdb.query = original_query
    assert.is_true(storage.ensure_schema("query-error"))
    assert.are.same(1, exec_calls)
    assert.is_true(storage.ensure_schema("query-error"))
    assert.are.same(1, exec_calls)
  end)

  it("leaves an unreadable database untouched", function()
    local path = storage.path_for("corrupt")
    vim.fn.mkdir(storage.base_dir(), "p")
    local file = assert(io.open(path, "wb"))
    file:write("NOT A DUCKDB DATABASE\0\255")
    file:close()
    local before = read_bytes(path)

    local notes, err = storage.select_all("corrupt")
    assert.is_nil(notes)
    assert.is_not_nil(err)
    assert.matches("failed to read schema version", err)
    assert.are.same(before, read_bytes(path))
  end)
end)
