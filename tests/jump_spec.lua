local notes = require("diffnotes.notes")
local model = require("diffnotes.model")

describe("diffnotes.notes.jump", function()
  local left_buf, right_buf
  local goto_result = true
  local snapshot

  before_each(function()
    left_buf = vim.api.nvim_create_buf(false, true)
    right_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, { "a", "b", "c", "d", "e" })
    vim.api.nvim_buf_set_lines(right_buf, 0, -1, false, { "x", "y", "z" })
    snapshot = { left_buf = left_buf, right_buf = right_buf }
    goto_result = true
    package.loaded["diffbandit"] = {
      get_session = function() return snapshot end,
      goto_file = function() return goto_result end,
    }
  end)

  after_each(function()
    package.loaded["diffbandit"] = nil
  end)

  -- obligation: contract-signature.DiffNoteNavigation.jump_to
  it("lands on the left pane and line for a left note", function()
    local note = model.note("1", "a", "x", model.target_line("f.lua", "left", 3))
    local ok, err = notes.jump(1, note)
    assert.is_nil(err)
    assert.is_true(ok)
    assert.are.same(left_buf, vim.api.nvim_get_current_buf())
    assert.are.same(3, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it("lands on the right pane for a right range note at its first line", function()
    local note = model.note("1", "a", "x", model.target_range("f.lua", "right", 2, 3))
    notes.jump(1, note)
    assert.are.same(right_buf, vim.api.nvim_get_current_buf())
    assert.are.same(2, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it("jumps a file note without moving the cursor", function()
    vim.api.nvim_win_set_buf(0, left_buf)
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    local ok = notes.jump(1, model.note("1", "a", "x", model.target_file("f.lua")))
    assert.is_true(ok)
    assert.are.same(left_buf, vim.api.nvim_get_current_buf())
    assert.are.same(5, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it("reports a missing file and leaves focus untouched", function()
    goto_result = false
    vim.api.nvim_win_set_buf(0, left_buf)
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    local note = model.note("1", "a", "x", model.target_line("f.lua", "left", 2))
    local ok, err = notes.jump(1, note)
    assert.is_nil(ok)
    assert.matches("file not in the review", err)
    assert.are.same(left_buf, vim.api.nvim_get_current_buf())
    assert.are.same(5, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it("reports a stale line without rewriting it", function()
    local note = model.note("1", "a", "x", model.target_line("f.lua", "left", 99))
    local ok, err = notes.jump(1, note)
    assert.is_nil(ok)
    assert.matches("stale location", err)
  end)
end)
