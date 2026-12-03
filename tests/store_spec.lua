local store = require("diffnotes.store")
local storage = require("diffnotes.storage")
local model = require("diffnotes.model")

describe("diffnotes.store", function()
  local function note(id, text)
    return model.note(id, "alice", text, model.target_line("f.lua", "left", 1))
  end

  before_each(function()
    store.reset()
    storage.clear("A")
    storage.clear("B")
  end)

  it("add + for_scope returns notes in insertion order", function()
    store.add("A", note("1", "first"))
    store.add("A", note("2", "second"))
    local notes = store.for_scope("A")
    assert.are.same(2, #notes)
    assert.are.same("first", notes[1].text)
    assert.are.same("second", notes[2].text)
  end)

  it("add persists to storage (survives a fresh load)", function()
    store.add("A", note("1", "persisted"))
    store.reset() -- simulate restart: cache gone
    local loaded = store.load("A")
    assert.are.same(1, #loaded)
    assert.are.same("persisted", loaded[1].text)
  end)

  it("for_scope returns a new array", function()
    store.add("A", note("1", "x"))
    local arr = store.for_scope("A")
    arr[1] = nil
    assert.are.same(1, store.count("A"))
  end)

  it("keeps two notes at the same location (no dedup)", function()
    store.add("A", note("1", "first"))
    store.add("A", note("2", "second"))
    assert.are.same(2, store.count("A"))
  end)

  -- obligation: entity-relationship.NoteScope.notes
  it("isolates scopes", function()
    store.add("A", note("1", "a"))
    store.add("B", note("2", "b"))
    assert.are.same(1, store.count("A"))
    assert.are.same(1, store.count("B"))
  end)

  it("all returns every cached note", function()
    store.add("A", note("1", "a"))
    store.add("B", note("2", "b"))
    assert.are.same(2, #store.all())
  end)

  it("clear_scope clears the cache and deletes the database", function()
    store.add("A", note("1", "x"))
    assert.is_true(store.clear_scope("A"))
    assert.are.same(0, store.count("A"))
    assert.is_false(storage.exists("A"))
  end)

  it("clear_scope on an empty scope returns true", function()
    assert.is_true(store.clear_scope("A"))
  end)
end)
