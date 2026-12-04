local marks = require("hunknotes.marks")
local model = require("hunknotes.model")

describe("hunknotes.marks", function()
  local left_buf, right_buf

  before_each(function()
    marks.reset()
    left_buf = vim.api.nvim_create_buf(false, true)
    right_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, { "a1", "a2", "a3", "a4", "a5" })
    vim.api.nvim_buf_set_lines(right_buf, 0, -1, false, { "b1", "b2", "b3", "b4", "b5" })
  end)

  local function snapshot()
    return { left_buf = left_buf, right_buf = right_buf, left_relpath = "f.lua", right_relpath = "f.lua" }
  end

  local function extmarks(bufnr)
    return vim.api.nvim_buf_get_extmarks(bufnr, marks.namespace(), 0, -1, {})
  end

  it("renders a left note on the left pane and a right note on the right pane", function()
    local notes = {
      model.note("1", "alice", "left", model.target_line("f.lua", "left", 2)),
      model.note("2", "bob", "right", model.target_line("f.lua", "right", 4)),
    }
    marks.refresh(1, snapshot(), notes)

    local le = extmarks(left_buf)
    local re = extmarks(right_buf)
    assert.are.same(1, #le)
    assert.are.same(1, #re)
    assert.are.same(1, le[1][2]) -- row 1 == line 2
    assert.are.same(3, re[1][2]) -- row 3 == line 4
  end)

  it("renders left and right independently at the same line number", function()
    local notes = {
      model.note("1", "alice", "l", model.target_line("f.lua", "left", 3)),
      model.note("2", "bob", "r", model.target_line("f.lua", "right", 3)),
    }
    marks.refresh(1, snapshot(), notes)

    local le = extmarks(left_buf)
    local re = extmarks(right_buf)
    assert.are.same(1, #le)
    assert.are.same(1, #re)
    assert.are.same(2, le[1][2])
    assert.are.same(2, re[1][2])
  end)

  it("renders a range note at its first line", function()
    local notes = {
      model.note("1", "alice", "r", model.target_range("f.lua", "left", 1, 3)),
    }
    marks.refresh(1, snapshot(), notes)
    assert.are.same(1, #extmarks(left_buf))
    assert.are.same(0, extmarks(left_buf)[1][2]) -- row 0 == line 1
  end)

  it("does not render notes for a different file", function()
    local notes = {
      model.note("1", "alice", "other", model.target_line("other.lua", "left", 2)),
      model.note("2", "bob", "r", model.target_line("other.lua", "right", 2)),
    }
    marks.refresh(1, snapshot(), notes)
    assert.are.same(0, #extmarks(left_buf))
    assert.are.same(0, #extmarks(right_buf))
  end)

  it("does not render file notes", function()
    local notes = {
      model.note("1", "alice", "f", model.target_file("f.lua")),
    }
    marks.refresh(1, snapshot(), notes)
    assert.are.same(0, #extmarks(left_buf))
    assert.are.same(0, #extmarks(right_buf))
  end)

  it("clear removes all marks for a tab", function()
    local notes = {
      model.note("1", "alice", "l", model.target_line("f.lua", "left", 2)),
      model.note("2", "bob", "r", model.target_line("f.lua", "right", 4)),
    }
    marks.refresh(1, snapshot(), notes)
    marks.clear(1)
    assert.are.same(0, #extmarks(left_buf))
    assert.are.same(0, #extmarks(right_buf))
  end)

  it("skips lines beyond the buffer end", function()
    local notes = {
      model.note("1", "alice", "l", model.target_line("f.lua", "left", 99)),
    }
    marks.refresh(1, snapshot(), notes)
    assert.are.same(0, #extmarks(left_buf))
  end)
end)
