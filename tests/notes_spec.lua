local notes = require("diffnotes.notes")
local session = require("diffnotes.session")
local store = require("diffnotes.store")
local marks = require("diffnotes.marks")
local model = require("diffnotes.model")

describe("diffnotes.notes", function()
  local left_buf, right_buf, panel_buf, snapshot
  local SCOPE = "test-scope"

  before_each(function()
    session.reset()
    store.reset()
    marks.reset()

    left_buf = vim.api.nvim_create_buf(false, true)
    right_buf = vim.api.nvim_create_buf(false, true)
    panel_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, { "a1", "a2", "a3" })
    vim.api.nvim_buf_set_lines(right_buf, 0, -1, false, { "b1", "b2", "b3" })

    snapshot = {
      id = "sess-1",
      tabpage = 1,
      kind = "diff",
      git_root = "/repo",
      left_buf = left_buf,
      right_buf = right_buf,
      left_relpath = "old/name.lua",
      right_relpath = "new/name.lua",
      left_path = "/repo/old/name.lua",
      right_path = "/repo/new/name.lua",
    }
    package.loaded["diffbandit"] = { get_session = function() return snapshot end }

    session.capture(1, snapshot, { key = SCOPE, label = "main" })
  end)

  after_each(function()
    package.loaded["diffbandit"] = nil
  end)

  local function focus(bufnr, line)
    vim.api.nvim_win_set_buf(0, bufnr)
    vim.api.nvim_win_set_cursor(0, { line or 1, 0 })
  end

  -- obligation: rule-success.QuickAddingNote
  it("adds a left line note from the left pane (rename: old path)", function()
    focus(left_buf, 2)
    local note, err = notes.add(1, "hello", { author = "alice" })
    assert.is_nil(err)
    assert.are.same(model.target_line("old/name.lua", "left", 2), note.target)
    assert.is_not_nil(note.id)
    assert.are.same(1, store.count(SCOPE))
  end)

  it("adds a right line note from the right pane (rename: new path)", function()
    focus(right_buf, 1)
    local note, err = notes.add(1, "world", { author = "alice" })
    assert.is_nil(err)
    assert.are.same(model.target_line("new/name.lua", "right", 1), note.target)
  end)

  it("rejects adding from a panel/gutter buffer", function()
    focus(panel_buf, 1)
    local note, err = notes.add(1, "x", { author = "alice" })
    assert.is_nil(note)
    assert.are.same("not on a diff pane", err)
    assert.are.same(0, store.count(SCOPE))
  end)

  it("adds a range note from a selection", function()
    focus(left_buf, 2)
    local note, err = notes.add(1, "span", { author = "alice", range = { first = 1, last = 3 } })
    assert.is_nil(err)
    assert.are.same(model.target_range("old/name.lua", "left", 1, 3), note.target)
  end)

  it("adds a file note for the active pane", function()
    focus(right_buf, 1)
    local note, err = notes.add(1, "file note", { author = "alice", file = true })
    assert.is_nil(err)
    assert.are.same(model.target_file("new/name.lua"), note.target)
  end)

  -- obligation: rule-failure.QuickAddingNote.1
  it("rejects empty text", function()
    focus(left_buf, 1)
    local note, err = notes.add(1, "", { author = "alice" })
    assert.is_nil(note)
    assert.are.same("empty note", err)
  end)

  it("renders the added note as a mark", function()
    focus(left_buf, 2)
    notes.add(1, "hello", { author = "alice" })
    local ns = marks.namespace()
    assert.are.same(1, #vim.api.nvim_buf_get_extmarks(left_buf, ns, 0, -1, {}))
    assert.are.same(0, #vim.api.nvim_buf_get_extmarks(right_buf, ns, 0, -1, {}))
  end)

  it("lists the scope's notes", function()
    focus(left_buf, 2)
    notes.add(1, "hello", { author = "alice" })
    local list, err = notes.list(1)
    assert.is_nil(err)
    assert.are.same(1, #list)
    assert.are.same("hello", list[1].text)
  end)

  it("exports the scope's notes as Markdown with path and side", function()
    focus(left_buf, 2)
    notes.add(1, "hello", { author = "alice" })
    local md, err = notes.export_markdown(1)
    assert.is_nil(err)
    assert.matches("old/name.lua", md)
    assert.matches("left line 2", md)
    assert.matches("hello", md)
  end)

  it("stamps origin metadata from the attachment scope", function()
    session.capture(1, snapshot, {
      key = SCOPE,
      label = "main",
      branch_name = "main",
      commit_oid = string.rep("d", 40),
      commit_sha = "ddd3333",
      short_sha = "ddd3333",
      pinned = false,
    })
    focus(left_buf, 2)
    local note, err = notes.add(1, "from review", { author = "alice" })
    assert.is_nil(err)
    assert.are.same("main", note.branch_name)
    assert.are.same(string.rep("d", 40), note.commit_oid)
    assert.are.same("ddd3333", note.commit_sha)

    store.reset()
    local persisted
    for _, candidate in ipairs(store.load(SCOPE)) do
      if candidate.id == note.id then
        persisted = candidate
      end
    end
    assert.is_not_nil(persisted)
    assert.are.same("main", persisted.branch_name)
    assert.are.same(string.rep("d", 40), persisted.commit_oid)
    assert.are.same("ddd3333", persisted.commit_sha)
  end)

  it("keeps direct add_target without origin nil-origin", function()
    local note, err = notes.add_target(SCOPE, "no origin", model.target_line("old/name.lua", "left", 1), { author = "alice" })
    assert.is_nil(err)
    assert.is_nil(note.branch_name)
    assert.is_nil(note.commit_oid)
    assert.is_nil(note.commit_sha)
  end)

  it("keeps notes added outside a review scope nil-origin", function()
    focus(left_buf, 2)
    local note, err = notes.add(1, "hello", { author = "alice" })
    assert.is_nil(err)
    assert.is_nil(note.branch_name)
    assert.is_nil(note.commit_oid)
    assert.is_nil(note.commit_sha)
  end)
end)
