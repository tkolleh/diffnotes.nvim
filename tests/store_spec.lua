local store = require("diffnotes.store")
local storage = require("diffnotes.storage")
local model = require("diffnotes.model")

local function ids(notes)
  return vim.tbl_map(function(note)
    return note.id
  end, notes)
end

describe("diffnotes.store", function()
  local original_insert
  local original_select_all
  local original_update
  local original_delete
  local original_resolve
  local original_clear

  local function note(id, text, created_at)
    local value = model.note(id, "alice", text, model.target_line("f.lua", "left", 1))
    value.created_at = created_at
    return value
  end

  before_each(function()
    original_insert = storage.insert
    original_select_all = storage.select_all
    original_update = storage.update
    original_delete = storage.delete
    original_resolve = storage.resolve
    original_clear = storage.clear
    store.reset()
    storage.clear("A")
    storage.clear("B")
  end)

  after_each(function()
    storage.insert = original_insert
    storage.select_all = original_select_all
    storage.update = original_update
    storage.delete = original_delete
    storage.resolve = original_resolve
    storage.clear = original_clear
  end)

  it("adds in recency order with id tiebreak and no resolved sink", function()
    local older = note("b", "older", 100)
    local tied_a = note("a", "resolved", 200)
    tied_a.resolved = true
    local tied_c = note("c", "tied", 200)
    local modified = note("d", "modified", 150)
    modified.modified_at = 300

    assert.is_not_nil(store.add("A", older))
    assert.is_not_nil(store.add("A", tied_c))
    assert.is_not_nil(store.add("A", modified))
    assert.is_not_nil(store.add("A", tied_a))
    assert.are.same({ "d", "a", "c", "b" }, ids(store.for_project("A")))
  end)

  it("normalizes add before persistence without mutating the caller", function()
    local input = note("1", "persisted")
    local added, err = store.add("A", input)
    assert.is_nil(err)
    assert.is_number(added.created_at)
    assert.is_nil(added.modified_at)
    assert.is_false(added.resolved)
    assert.are.same("A", added.scope)
    assert.is_nil(input.created_at)
    assert.is_nil(input.resolved)
    assert.is_nil(input.scope)

    added.text = "caller mutation"
    added.target.line = 99
    assert.are.same("persisted", store.for_project("A")[1].text)
    assert.are.same(1, store.for_project("A")[1].target.line)

    store.reset()
    local loaded = assert(store.load("A"))
    assert.are.same(1, #loaded)
    assert.are.same("persisted", loaded[1].text)
    assert.are.same(added.created_at, loaded[1].created_at)
    assert.is_false(loaded[1].resolved)
    assert.are.same("A", loaded[1].scope)
  end)

  it("returns deep value copies from load and every getter", function()
    store.add("A", note("1", "original", 100))
    local scoped = store.for_project("A")
    scoped[1].text = "scoped mutation"
    scoped[1].target.line = 99
    scoped[1].scope = "foreign"

    local all = store.all()
    all[1].text = "all mutation"
    all[1].target.line = 98

    local loaded = assert(store.load("A"))
    loaded[1].text = "load mutation"
    loaded[1].target.line = 97

    local current = store.for_project("A")[1]
    assert.are.same("original", current.text)
    assert.are.same(1, current.target.line)
    assert.are.same("A", current.scope)
  end)

  it("returns all notes deterministically by scope then recency", function()
    store.add("B", note("b", "scope B", 100))
    store.add("A", note("a", "older A", 200))
    store.add("A", note("c", "newer A", 300))

    local all = store.all()
    assert.are.same({ "c", "a", "b" }, ids(all))
    assert.are.same({ "A", "A", "B" }, vim.tbl_map(function(value)
      return value.scope
    end, all))
  end)

  it("updates only body and modification time and persists the result", function()
    store.add("A", note("1", "before", 100))
    local candidate = store.for_project("A")[1]
    candidate.text = "after"
    candidate.modified_at = 200
    candidate.author = "mallory"
    candidate.target.line = 99
    candidate.created_at = 50
    candidate.resolved = true

    local updated, err = store.update("A", candidate)
    assert.is_nil(err)
    assert.are.same("after", updated.text)
    assert.are.same(200, updated.modified_at)
    assert.are.same(100, updated.created_at)
    assert.are.same("alice", updated.author)
    assert.are.same(1, updated.target.line)
    assert.is_false(updated.resolved)

    store.reset()
    local persisted = store.load("A")[1]
    assert.are.same("after", persisted.text)
    assert.are.same(200, persisted.modified_at)
    assert.are.same(100, persisted.created_at)
    assert.are.same(1, persisted.target.line)
    assert.is_false(persisted.resolved)
  end)

  it("re-sorts after update", function()
    store.add("A", note("a", "older", 100))
    store.add("A", note("b", "newer", 200))
    local candidate = store.for_project("A")[1]
    assert.are.same("b", candidate.id)
    candidate = store.for_project("A")[2]
    candidate.text = "newest"
    candidate.modified_at = 300

    assert.is_not_nil(store.update("A", candidate))
    assert.are.same({ "a", "b" }, ids(store.for_project("A")))
  end)

  it("deletes only the selected note and persists the deletion", function()
    store.add("A", note("a", "remove", 100))
    store.add("A", note("b", "keep", 200))
    assert.is_true(store.delete("A", "a"))
    assert.are.same({ "b" }, ids(store.for_project("A")))

    store.reset()
    assert.are.same({ "b" }, ids(store.load("A")))
  end)

  it("sets resolved booleans, updates recency, and persists both transitions", function()
    store.add("A", note("a", "toggle", 100))
    store.add("A", note("b", "other", 200))

    local resolved, err = store.resolve("A", "a", true, 300)
    assert.is_nil(err)
    assert.is_true(resolved.resolved)
    assert.are.same(300, resolved.modified_at)
    assert.are.same({ "a", "b" }, ids(store.for_project("A")))

    local unresolved = store.resolve("A", "a", false, 400)
    assert.is_false(unresolved.resolved)
    assert.are.same(400, unresolved.modified_at)

    store.reset()
    local persisted = store.load("A")[1]
    assert.are.same("a", persisted.id)
    assert.is_false(persisted.resolved)
    assert.are.same(400, persisted.modified_at)
  end)

  it("validates note existence and modification time before writes", function()
    store.add("A", note("a", "visible", 100))
    local before = store.for_project("A")

    local updated, update_err = store.update("A", note("missing", "x", 100))
    assert.is_nil(updated)
    assert.matches("note not found", update_err)
    local deleted, delete_err = store.delete("A", "missing")
    assert.is_nil(deleted)
    assert.matches("note not found", delete_err)
    local resolved, resolve_err = store.resolve("A", "missing", true, 200)
    assert.is_nil(resolved)
    assert.matches("note not found", resolve_err)

    local candidate = store.for_project("A")[1]
    candidate.modified_at = 50
    local invalid_update, modified_err = store.update("A", candidate)
    assert.is_nil(invalid_update)
    assert.matches("modified_at cannot precede created_at", modified_err)
    local invalid_resolve, resolve_time_err = store.resolve("A", "a", true, 50)
    assert.is_nil(invalid_resolve)
    assert.matches("modified_at cannot precede created_at", resolve_time_err)
    local invalid_add = note("bad", "bad", 100)
    invalid_add.modified_at = 50
    local added, add_err = store.add("A", invalid_add)
    assert.is_nil(added)
    assert.matches("modified_at cannot precede created_at", add_err)
    assert.are.same(before, store.for_project("A"))
  end)

  it("preserves visible state for every failed durable operation", function()
    store.add("A", note("a", "visible", 100))
    store.add("A", note("b", "other", 200))
    local before = store.for_project("A")

    storage.insert = function()
      return nil, "injected insert failure"
    end
    local added, add_err = store.add("A", note("c", "not visible", 300))
    assert.is_nil(added)
    assert.matches("insert failure", add_err)
    assert.are.same(before, store.for_project("A"))
    storage.insert = original_insert

    local candidate = store.for_project("A")[2]
    candidate.text = "not persisted"
    candidate.modified_at = 300
    storage.update = function()
      return nil, "injected update failure"
    end
    local updated, update_err = store.update("A", candidate)
    assert.is_nil(updated)
    assert.matches("update failure", update_err)
    assert.are.same(before, store.for_project("A"))
    storage.update = original_update

    storage.resolve = function()
      return nil, "injected resolve failure"
    end
    local resolved, resolve_err = store.resolve("A", "a", true, 300)
    assert.is_nil(resolved)
    assert.matches("resolve failure", resolve_err)
    assert.are.same(before, store.for_project("A"))
    storage.resolve = original_resolve

    storage.delete = function()
      return nil, "injected delete failure"
    end
    local deleted, delete_err = store.delete("A", "a")
    assert.is_nil(deleted)
    assert.matches("delete failure", delete_err)
    assert.are.same(before, store.for_project("A"))
    storage.delete = original_delete

    storage.clear = function()
      return nil, "injected clear failure"
    end
    local cleared, clear_err = store.clear_project("A")
    assert.is_nil(cleared)
    assert.matches("clear failure", clear_err)
    assert.are.same(before, store.for_project("A"))
    assert.is_true(storage.exists("A"))
    storage.clear = original_clear

    storage.select_all = function()
      return nil, "injected load failure"
    end
    local loaded, load_err = store.load("A")
    assert.is_nil(loaded)
    assert.matches("load failure", load_err)
    assert.are.same(before, store.for_project("A"))
  end)

  it("keeps projects isolated", function()
    store.add("A", note("1", "a", 100))
    store.add("B", note("2", "b", 100))
    assert.are.same(1, store.count("A"))
    assert.are.same(1, store.count("B"))
  end)

  it("clears cache only after successful database deletion", function()
    store.add("A", note("1", "x", 100))
    assert.is_true(store.clear_project("A"))
    assert.are.same(0, store.count("A"))
    assert.is_false(storage.exists("A"))
  end)

  it("round-trips origin and preserves it across update and resolve", function()
    local with_origin = note("origin", "from main", 100)
    with_origin.branch_name = "main"
    with_origin.commit_oid = string.rep("c", 40)
    with_origin.commit_sha = "ccc2222"
    local added = assert(store.add("A", with_origin))
    assert.are.same("main", added.branch_name)
    assert.are.same(string.rep("c", 40), added.commit_oid)
    assert.are.same("ccc2222", added.commit_sha)

    local updated = assert(store.update("A", { id = "origin", text = "edited", modified_at = 200 }))
    assert.are.same("main", updated.branch_name)
    assert.are.same("ccc2222", updated.commit_sha)

    local resolved = assert(store.resolve("A", "origin", true, 300))
    assert.are.same("main", resolved.branch_name)
    assert.are.same("ccc2222", resolved.commit_sha)

    store.reset()
    local persisted = store.load("A")[1]
    assert.are.same("edited", persisted.text)
    assert.are.same("main", persisted.branch_name)
    assert.are.same(string.rep("c", 40), persisted.commit_oid)
    assert.are.same("ccc2222", persisted.commit_sha)
    assert.is_true(persisted.resolved)
  end)

  it("rejects non-string origin fields before persisting", function()
    local bad = note("bad-origin", "x", 100)
    bad.branch_name = 42
    local added, err = store.add("A", bad)
    assert.is_nil(added)
    assert.matches("branch_name must be a string or nil", err)
    assert.are.same(0, store.count("A"))

    local bad_sha = note("bad-sha", "x", 100)
    bad_sha.commit_sha = true
    local added_sha, sha_err = store.add("A", bad_sha)
    assert.is_nil(added_sha)
    assert.matches("commit_sha must be a string or nil", sha_err)
  end)

  it("clear_project on an empty project returns true", function()
    assert.is_true(store.clear_project("A"))
  end)
end)
