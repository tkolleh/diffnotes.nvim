local storage = require("diffnotes.storage")
local model = require("diffnotes.model")
local duckdb = require("diffnotes.duckdb")

describe("diffnotes.storage", function()
  local original_exec
  local original_query

  before_each(function()
    original_exec = duckdb.exec
    original_query = duckdb.query
    storage.clear("aaaaaaaaaaaa")
    storage.clear("bbbbbbbbbbbb")
  end)

  after_each(function()
    duckdb.exec = original_exec
    duckdb.query = original_query
  end)

  local function note(id, kind, side, n1, n2)
    local target
    if kind == "file" then
      target = model.target_file("a.txt")
    elseif kind == "line" then
      target = model.target_line("a.txt", side, n1)
    else
      target = model.target_range("a.txt", side, n1, n2)
    end
    return { id = id, author = "alice", text = "hello", target = target, created_at = 12345 }
  end

  -- obligation: surface-provides.NoteStore
  it("roundtrips a line note", function()
    assert.is_true(storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2)))
    local notes = storage.select_all("aaaaaaaaaaaa")
    assert.are.same(1, #notes)
    assert.are.same("1", notes[1].id)
    assert.are.same("left", notes[1].target.side)
    assert.are.same(2, notes[1].target.line)
    assert.are.same(12345, notes[1].created_at)
    assert.is_nil(notes[1].modified_at)
    assert.is_false(notes[1].resolved)
  end)

  it("roundtrips file and range notes with NULL columns decoded to absence", function()
    storage.insert("aaaaaaaaaaaa", note("f", "file"))
    storage.insert("aaaaaaaaaaaa", note("r", "range", "right", 4, 9))
    local notes = storage.select_all("aaaaaaaaaaaa")
    local by_id = {}
    for _, n in ipairs(notes) do
      by_id[n.id] = n
    end
    assert.are.same("file", by_id.f.target.kind)
    assert.is_nil(by_id.f.target.side)
    assert.are.same("range", by_id.r.target.kind)
    assert.are.same("right", by_id.r.target.side)
    assert.are.same(4, by_id.r.target.first)
    assert.are.same(9, by_id.r.target.last)
  end)

  it("roundtrips multi-line text with quotes and newlines", function()
    local text = "line one\nit's got 'quotes'\nline three"
    local n = { id = "q", author = "alice", text = text, target = model.target_line("a.txt", "left", 1), created_at = 1 }
    storage.insert("aaaaaaaaaaaa", n)
    local notes = storage.select_all("aaaaaaaaaaaa")
    assert.are.same(text, notes[1].text)
  end)

  it("preserves multiple notes at the same location", function()
    storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2))
    storage.insert("aaaaaaaaaaaa", note("2", "line", "left", 2))
    assert.are.same(2, #storage.select_all("aaaaaaaaaaaa"))
  end)

  -- obligation: surface-exposure.NoteStore
  it("isolates projects in separate databases", function()
    storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2))
    storage.insert("bbbbbbbbbbbb", note("2", "line", "right", 3))
    assert.are.same(1, #storage.select_all("aaaaaaaaaaaa"))
    assert.are.same(1, #storage.select_all("bbbbbbbbbbbb"))
  end)

  it("clear deletes only its own database", function()
    storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2))
    storage.insert("bbbbbbbbbbbb", note("2", "line", "left", 2))
    assert.is_true(storage.clear("aaaaaaaaaaaa"))
    assert.is_false(storage.exists("aaaaaaaaaaaa"))
    assert.is_true(storage.exists("bbbbbbbbbbbb"))
  end)

  it("leaves a predecessor sentinel byte-for-byte unchanged", function()
    local predecessor = storage.base_dir() .. "/review"
    vim.fn.mkdir(predecessor, "p")
    local sentinel = predecessor .. "/sentinel.bin"
    local bytes = "PREDECESSOR\0binary\255data"
    local f = io.open(sentinel, "wb")
    f:write(bytes)
    f:close()

    storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2))
    storage.clear("aaaaaaaaaaaa")

    local g = io.open(sentinel, "rb")
    local got = g:read("*a")
    g:close()
    assert.are.same(bytes, got)
  end)

  it("memoizes schema setup per path and invalidates it on clear", function()
    local exec_calls, query_calls = 0, 0
    local readonly = {}
    duckdb.exec = function(...)
      exec_calls = exec_calls + 1
      return original_exec(...)
    end
    duckdb.query = function(path, sql, opts)
      query_calls = query_calls + 1
      readonly[query_calls] = opts and opts.readonly == true
      return original_query(path, sql, opts)
    end

    assert.is_true(storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2)))
    assert.are.same(2, exec_calls) -- schema + insert
    assert.is_true(storage.insert("aaaaaaaaaaaa", note("2", "line", "left", 3)))
    assert.are.same(3, exec_calls) -- insert only
    assert.is_true(storage.insert("bbbbbbbbbbbb", note("3", "line", "right", 4)))
    assert.are.same(5, exec_calls) -- independent path: schema + insert

    assert.are.same(2, #storage.select_all("aaaaaaaaaaaa"))
    assert.are.same(5, exec_calls)
    assert.are.same(1, query_calls)
    assert.is_true(storage.clear("aaaaaaaaaaaa"))
    assert.are.same({}, storage.select_all("aaaaaaaaaaaa"))
    assert.are.same(6, exec_calls) -- schema recreated after clear
    assert.are.same(2, query_calls)
    assert.are.same({ true, true }, readonly)
  end)

  it("retries schema setup after an error instead of memoizing failure", function()
    local exec_calls = 0
    duckdb.exec = function(...)
      exec_calls = exec_calls + 1
      if exec_calls == 1 then
        return nil, "injected schema error"
      end
      return original_exec(...)
    end

    local ok, err = storage.ensure_schema("aaaaaaaaaaaa")
    assert.is_nil(ok)
    assert.matches("injected schema error", err)
    assert.is_true(storage.ensure_schema("aaaaaaaaaaaa"))
    assert.are.same(2, exec_calls)
  end)

  it("bootstraps again when a memoized DB file is deleted externally", function()
    assert.is_true(storage.ensure_schema("aaaaaaaaaaaa"))
    assert.is_true(os.remove(storage.path_for("aaaaaaaaaaaa")))

    local notes, err = storage.select_all("aaaaaaaaaaaa")
    assert.is_nil(err)
    assert.are.same({}, notes)
    assert.is_true(storage.exists("aaaaaaaaaaaa"))
  end)

  it("uses readonly SELECTs for existing schema checks and note reads", function()
    assert.is_true(storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2)))
    package.loaded["diffnotes.storage"] = nil
    storage = require("diffnotes.storage") -- fresh process: empty schema memo

    local readonly = {}
    duckdb.query = function(path, sql, opts)
      readonly[#readonly + 1] = opts and opts.readonly == true
      return original_query(path, sql, opts)
    end
    assert.are.same(1, #storage.select_all("aaaaaaaaaaaa"))
    assert.are.same({ true, true }, readonly)
  end)

  -- obligation: surface-actor.NoteStore
  it("rejects an unsupported (newer) schema without modifying it", function()
    storage.insert("aaaaaaaaaaaa", note("1", "line", "left", 2))
    -- Simulate a future schema version.
    duckdb.exec(storage.path_for("aaaaaaaaaaaa"), "UPDATE meta SET value = '99' WHERE key = 'schema_version'")
    package.loaded["diffnotes.storage"] = nil
    storage = require("diffnotes.storage") -- fresh process must validate the existing file

    local ok, err = storage.insert("aaaaaaaaaaaa", note("2", "line", "left", 3))
    assert.is_nil(ok)
    assert.matches("unsupported schema version", err)
  end)
end)
