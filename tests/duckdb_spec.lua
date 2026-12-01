local duckdb = require("diffnotes.duckdb")

describe("diffnotes.duckdb", function()
  local db_path

  before_each(function()
    db_path = vim.fn.tempname() .. ".db"
  end)

  after_each(function()
    -- Cleanup is optional; ignore failures (e.g. already removed).
    vim.uv.fs_unlink(db_path)
    vim.uv.fs_unlink(db_path .. ".wal")
  end)

  it("exec CREATE TABLE then query INSERT/SELECT roundtrip returns the expected rows", function()
    local ok, err = duckdb.exec(db_path, "CREATE TABLE notes (id INTEGER, text TEXT)")
    assert.is_nil(err)
    assert.is_true(ok)

    ok, err = duckdb.exec(db_path, "INSERT INTO notes VALUES (1, 'hello'), (2, 'world')")
    assert.is_nil(err)
    assert.is_true(ok)

    local rows, qerr = duckdb.query(db_path, "SELECT id, text FROM notes ORDER BY id")
    assert.is_nil(qerr)
    assert.are.same({
      { id = 1, text = "hello" },
      { id = 2, text = "world" },
    }, rows)
  end)

  it("query returns JSON-decoded values with correct types", function()
    local ok, err = duckdb.exec(db_path, "CREATE TABLE t (a TEXT, b INTEGER, c INTEGER)")
    assert.is_nil(err)
    assert.is_true(ok)

    ok, err = duckdb.exec(db_path, "INSERT INTO t VALUES ('x', 42, NULL)")
    assert.is_nil(err)
    assert.is_true(ok)

    local rows, qerr = duckdb.query(db_path, "SELECT a, b, c FROM t")
    assert.is_nil(qerr)
    assert.are.same(1, #rows)

    local row = rows[1]
    assert.is_string(row.a)
    assert.are.same("x", row.a)
    assert.is_number(row.b)
    assert.are.same(42, row.b)
    -- JSON null decodes to vim.NIL, not Lua nil.
    assert.are.same(vim.NIL, row.c)
  end)

  it("exec on a bad statement returns nil, err (non-empty)", function()
    local ok, err = duckdb.exec(db_path, "CREATE TABLE broken (x INTEGER); CREATE TABLE broken (x INTEGER)")
    assert.is_nil(ok)
    assert.is_not_nil(err)
    assert.is_true(err ~= "")
  end)

  it("query on a missing table returns nil, err", function()
    local rows, err = duckdb.query(db_path, "SELECT * FROM missing_table")
    assert.is_nil(rows)
    assert.is_not_nil(err)
    assert.is_true(err ~= "")
  end)

  it("query on an empty table returns an empty list", function()
    local ok, err = duckdb.exec(db_path, "CREATE TABLE t (id INTEGER)")
    assert.is_nil(err)
    assert.is_true(ok)

    local rows, qerr = duckdb.query(db_path, "SELECT id FROM t")
    assert.is_nil(qerr)
    assert.are.same({}, rows)
  end)
end)
