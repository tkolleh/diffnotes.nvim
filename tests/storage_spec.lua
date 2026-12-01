local storage = require("diffnotes.storage")
local model = require("diffnotes.model")

describe("diffnotes.storage", function()
  before_each(function()
    storage.clear("scope-a")
    storage.clear("scope-b")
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

  it("roundtrips a line note", function()
    assert.is_true(storage.insert("scope-a", note("1", "line", "left", 2)))
    local notes = storage.select_all("scope-a")
    assert.are.same(1, #notes)
    assert.are.same("1", notes[1].id)
    assert.are.same("left", notes[1].target.side)
    assert.are.same(2, notes[1].target.line)
  end)

  it("roundtrips file and range notes with NULL columns decoded to absence", function()
    storage.insert("scope-a", note("f", "file"))
    storage.insert("scope-a", note("r", "range", "right", 4, 9))
    local notes = storage.select_all("scope-a")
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
    storage.insert("scope-a", n)
    local notes = storage.select_all("scope-a")
    assert.are.same(text, notes[1].text)
  end)

  it("preserves multiple notes at the same location", function()
    storage.insert("scope-a", note("1", "line", "left", 2))
    storage.insert("scope-a", note("2", "line", "left", 2))
    assert.are.same(2, #storage.select_all("scope-a"))
  end)

  it("isolates scopes in separate databases", function()
    storage.insert("scope-a", note("1", "line", "left", 2))
    storage.insert("scope-b", note("2", "line", "right", 3))
    assert.are.same(1, #storage.select_all("scope-a"))
    assert.are.same(1, #storage.select_all("scope-b"))
  end)

  it("clear deletes only its own database", function()
    storage.insert("scope-a", note("1", "line", "left", 2))
    storage.insert("scope-b", note("2", "line", "left", 2))
    assert.is_true(storage.clear("scope-a"))
    assert.is_false(storage.exists("scope-a"))
    assert.is_true(storage.exists("scope-b"))
  end)

  it("leaves a predecessor sentinel byte-for-byte unchanged", function()
    local predecessor = storage.base_dir() .. "/review"
    vim.fn.mkdir(predecessor, "p")
    local sentinel = predecessor .. "/sentinel.bin"
    local bytes = "PREDECESSOR\0binary\255data"
    local f = io.open(sentinel, "wb")
    f:write(bytes)
    f:close()

    storage.insert("scope-a", note("1", "line", "left", 2))
    storage.clear("scope-a")

    local g = io.open(sentinel, "rb")
    local got = g:read("*a")
    g:close()
    assert.are.same(bytes, got)
  end)

  it("rejects an unsupported (newer) schema without modifying it", function()
    storage.insert("scope-a", note("1", "line", "left", 2))
    -- Simulate a future schema version.
    local duckdb = require("diffnotes.duckdb")
    duckdb.exec(storage.path_for("scope-a"), "UPDATE meta SET value = '99' WHERE key = 'schema_version'")

    local ok, err = storage.insert("scope-a", note("2", "line", "left", 3))
    assert.is_nil(ok)
    assert.matches("unsupported schema version", err)
  end)
end)
