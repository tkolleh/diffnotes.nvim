local storage = require("hunknotes.storage")
local model = require("hunknotes.model")
local duckdb = require("hunknotes.duckdb")

local PID = "cccccccccccc"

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
  "INSERT INTO meta (key, value) VALUES ('schema_version', '2');",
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

--- Create a real v2 database file with one legacy note.
local function create_v2(project_id)
  local path = storage.path_for(project_id)
  assert(duckdb.exec(path, CREATE_V2))
  assert(duckdb.exec(path, table.concat({
    "INSERT INTO notes VALUES ('legacy', 'alice', 'legacy text', 'line', 'a.txt', 'left', 2, NULL, 12345, NULL, FALSE)",
  })))
  return path
end

describe("hunknotes.storage schema v3", function()
  local original_exec
  local original_query

  before_each(function()
    original_exec = duckdb.exec
    original_query = duckdb.query
    for _, project_id in ipairs({ PID, "dddddddddddd", "eeeeeeeeeeee", "ffffffffffff" }) do
      storage.clear(project_id)
    end
  end)

  after_each(function()
    duckdb.exec = original_exec
    duckdb.query = original_query
  end)

  -- obligation: surface-provides.NoteStore
  -- obligation: entity-optional.Note.origin_branch
  -- obligation: entity-optional.Note.origin_commit_oid
  -- obligation: entity-optional.Note.origin_commit_sha
  it("creates fresh v3 storage and roundtrips every column including origin", function()
    local with_origin = note("with-origin", 12345)
    with_origin.modified_at = 12350
    with_origin.resolved = true
    with_origin.branch_name = "feature/a"
    with_origin.commit_oid = string.rep("a", 40)
    with_origin.commit_sha = "abc1234"
    assert.is_true(storage.insert(PID, with_origin))

    local without_origin = note("nil-origin", 12345)
    assert.is_true(storage.insert(PID, without_origin))

    local notes = assert(storage.select_all(PID))
    local by_id = {}
    for _, value in ipairs(notes) do
      by_id[value.id] = value
    end
    assert.are.same(12345, by_id["with-origin"].created_at)
    assert.are.same(12350, by_id["with-origin"].modified_at)
    assert.is_true(by_id["with-origin"].resolved)
    assert.are.same("feature/a", by_id["with-origin"].branch_name)
    assert.are.same(string.rep("a", 40), by_id["with-origin"].commit_oid)
    assert.are.same("abc1234", by_id["with-origin"].commit_sha)

    assert.is_nil(by_id["nil-origin"].modified_at)
    assert.is_false(by_id["nil-origin"].resolved)
    assert.is_nil(by_id["nil-origin"].branch_name)
    assert.is_nil(by_id["nil-origin"].commit_oid)
    assert.is_nil(by_id["nil-origin"].commit_sha)

    local rows = assert(original_query(storage.path_for(PID),
      "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true }))
    assert.are.same("3", rows[1].value)
    local columns = assert(original_query(storage.path_for(PID), "PRAGMA table_info(notes)", { readonly = true }))
    local names = vim.tbl_map(function(column)
      return column.name
    end, columns)
    assert.are.same({
      "id", "author", "text", "target_kind", "path", "side", "start_line", "end_line",
      "created_at", "modified_at", "resolved", "branch_name", "commit_oid", "commit_sha",
    }, names)
    local scopes = assert(original_query(storage.path_for(PID),
      "SELECT COUNT(*) AS count FROM information_schema.tables WHERE table_name = 'scopes'", { readonly = true }))
    assert.are.same(0, scopes[1].count)
  end)

  it("selects recency descending with id ascending and no resolved sink", function()
    local older = note("b", 100)
    local tied_a = note("a", 200)
    tied_a.resolved = true
    local tied_c = note("c", 200)
    local modified = note("d", 150)
    modified.modified_at = 300
    for _, value in ipairs({ older, tied_c, modified, tied_a }) do
      assert.is_true(storage.insert(PID, value))
    end

    local notes = assert(storage.select_all(PID))
    assert.are.same({ "d", "a", "c", "b" }, vim.tbl_map(function(value)
      return value.id
    end, notes))
  end)

  it("preserves origin on update and resolve", function()
    local with_origin = note("o", 100)
    with_origin.branch_name = "main"
    with_origin.commit_oid = string.rep("b", 40)
    with_origin.commit_sha = "bbb1111"
    assert.is_true(storage.insert(PID, with_origin))

    assert.is_true(storage.update(PID, { id = "o", text = "edited", modified_at = 200 }))
    assert.is_true(storage.resolve(PID, "o", true, 300))

    local notes = assert(storage.select_all(PID))
    assert.are.same(1, #notes)
    assert.are.same("edited", notes[1].text)
    assert.are.same("main", notes[1].branch_name)
    assert.are.same(string.rep("b", 40), notes[1].commit_oid)
    assert.are.same("bbb1111", notes[1].commit_sha)
    assert.are.same(300, notes[1].modified_at)
    assert.is_true(notes[1].resolved)
  end)

  -- obligation: invariant.NoteAnchor.AnchorShapeMatchesKind
  -- obligation: invariant.NoteAnchor.AnchorLinesArePositiveAndOrdered
  it("rejects inserts violating the target-shape CHECK constraints", function()
    assert.is_true(storage.ensure_schema(PID))
    local function violating(sql)
      local ok, err = duckdb.exec(storage.path_for(PID), sql)
      assert.is_nil(ok)
      assert.matches("Constraint", err)
    end
    violating("INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at) VALUES ('bad-file', 'a', 'x', 'file', 'a.txt', 'left', NULL, NULL, 1)")
    violating("INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at) VALUES ('bad-line-side', 'a', 'x', 'line', 'a.txt', 'up', 2, NULL, 1)")
    violating("INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at) VALUES ('bad-line-zero', 'a', 'x', 'line', 'a.txt', 'left', 0, NULL, 1)")
    violating("INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at) VALUES ('bad-line-end', 'a', 'x', 'line', 'a.txt', 'left', 2, 5, 1)")
    violating("INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at) VALUES ('bad-range-order', 'a', 'x', 'range', 'a.txt', 'left', 5, 2, 1)")
    assert.are.same({}, storage.select_all(PID))
  end)

  -- obligation: invariant.Note.ModificationDoesNotPrecedeCreation
  it("rejects inserts whose modification precedes creation", function()
    assert.is_true(storage.ensure_schema(PID))
    local ok, err = duckdb.exec(storage.path_for(PID),
      "INSERT INTO notes (id, author, text, target_kind, path, side, start_line, end_line, created_at, modified_at) VALUES ('bad-time', 'a', 'x', 'line', 'a.txt', 'left', 2, NULL, 10, 5)")
    assert.is_nil(ok)
    assert.matches("Constraint", err)
    assert.are.same({}, storage.select_all(PID))
  end)

  it("rejects legacy v2 and unknown versions byte-for-byte without writes", function()
    for index, version in ipairs({ "2", "4", "garbage" }) do
      local project_id = "ddddddddddd" .. tostring(index)
      storage.clear(project_id)
      local path = create_v2(project_id)
      assert(duckdb.exec(path, "UPDATE meta SET value = '" .. version .. "' WHERE key = 'schema_version'"))
      local before = read_bytes(path)

      local ok, err = storage.insert(project_id, note("no-write", 20000))
      assert.is_nil(ok)
      assert.matches("unsupported schema version: " .. version, err)
      assert.are.same(before, read_bytes(path))
      assert.is_true(storage.exists(project_id))
    end
  end)

  it("rejects missing and malformed versions without resetting the file", function()
    local missing_path = create_v2("eeeeeeeeeeee")
    assert(duckdb.exec(missing_path, "DELETE FROM meta WHERE key = 'schema_version'"))
    local missing_before = read_bytes(missing_path)
    local missing, missing_err = storage.select_all("eeeeeeeeeeee")
    assert.is_nil(missing)
    assert.matches("missing schema version", missing_err)
    assert.are.same(missing_before, read_bytes(missing_path))

    local malformed_path = create_v2("ffffffffffff")
    assert(duckdb.exec(malformed_path, "UPDATE meta SET value = '' WHERE key = 'schema_version'"))
    local malformed_before = read_bytes(malformed_path)
    local malformed, malformed_err = storage.select_all("ffffffffffff")
    assert.is_nil(malformed)
    assert.matches("malformed schema version", malformed_err)
    assert.are.same(malformed_before, read_bytes(malformed_path))
  end)

  it("leaves an unreadable database untouched", function()
    local path = storage.path_for(PID)
    vim.fn.mkdir(storage.base_dir(), "p")
    local file = assert(io.open(path, "wb"))
    file:write("NOT A DUCKDB DATABASE\0\255")
    file:close()
    local before = read_bytes(path)

    local notes, err = storage.select_all(PID)
    assert.is_nil(notes)
    assert.is_not_nil(err)
    assert.matches("failed to read schema version", err)
    assert.are.same(before, read_bytes(path))
  end)

  it("clear deletes the database and its WAL sidecar", function()
    assert.is_true(storage.insert(PID, note("1", 100)))
    local path = storage.path_for(PID)
    local wal = path .. ".wal"
    local sentinel = assert(io.open(wal, "wb"))
    sentinel:write("WAL SENTINEL")
    sentinel:close()

    assert.is_true(storage.clear(PID))
    assert.is_nil(vim.uv.fs_stat(path))
    assert.is_nil(vim.uv.fs_stat(wal))
    -- The project DB is recreated fresh and empty on next use.
    assert.are.same({}, storage.select_all(PID))
  end)

  it("failed clear preserves the database", function()
    assert.is_true(storage.insert(PID, note("1", 100)))
    local path = storage.path_for(PID)
    local original_remove = os.remove
    os.remove = function()
      return nil, "injected removal failure"
    end
    local ok, err = storage.clear(PID)
    os.remove = original_remove
    assert.is_nil(ok)
    assert.matches("injected removal failure", err)
    assert.is_true(storage.exists(PID))
    assert.are.same(1, #storage.select_all(PID))
  end)

  -- obligation: rule-success.ClearingConfirmedProject
  it("project-wide clear removes notes from every branch origin and leaves another project byte-for-byte", function()
    local other = "abababababab"
    storage.clear(other)
    local from_main = note("main-note", 100)
    from_main.branch_name = "main"
    from_main.commit_oid = string.rep("a", 40)
    from_main.commit_sha = "aaa1111"
    local from_feature = note("feature-note", 200)
    from_feature.branch_name = "feature"
    from_feature.commit_oid = string.rep("b", 40)
    from_feature.commit_sha = "bbb2222"
    assert.is_true(storage.insert(PID, from_main))
    assert.is_true(storage.insert(PID, from_feature))
    assert.is_true(storage.insert(other, note("other-note", 100)))

    local other_before = read_bytes(storage.path_for(other))

    assert.is_true(storage.clear(PID))
    assert.is_false(storage.exists(PID))
    assert.is_nil(vim.uv.fs_stat(storage.path_for(PID) .. ".wal"))
    assert.are.same({}, storage.select_all(PID))

    -- The other project is untouched, byte for byte.
    assert.are.same(other_before, read_bytes(storage.path_for(other)))
    local other_notes = assert(storage.select_all(other))
    assert.are.same(1, #other_notes)
    assert.are.same("other-note", other_notes[1].id)
    storage.clear(other)
  end)

  it("invalidates the schema memo on clear so the next use recreates v3", function()
    assert.is_true(storage.insert(PID, note("1", 100)))
    assert.is_true(storage.ensure_schema(PID))

    local path = storage.path_for(PID)
    assert.is_true(os.remove(path))
    assert.are.same({}, storage.select_all(PID))
    assert.is_true(storage.exists(PID))
    local rows = assert(original_query(storage.path_for(PID),
      "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true }))
    assert.are.same("3", rows[1].value)
  end)
end)
