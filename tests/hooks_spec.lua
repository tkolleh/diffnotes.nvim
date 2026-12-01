local hooks = require("diffnotes.hooks")
local session = require("diffnotes.session")
local store = require("diffnotes.store")
local marks = require("diffnotes.marks")
local keymaps = require("diffnotes.keymaps")
local model = require("diffnotes.model")

describe("diffnotes.hooks", function()
  local left_buf, right_buf, snapshot

  before_each(function()
    session.reset()
    store.reset()
    marks.reset()
    keymaps.reset()

    left_buf = vim.api.nvim_create_buf(false, true)
    right_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, { "a", "b", "c" })
    vim.api.nvim_buf_set_lines(right_buf, 0, -1, false, { "x", "y", "z" })

    snapshot = {
      id = "sess-1",
      tabpage = 1,
      kind = "diff",
      git_root = "/repo",
      left_buf = left_buf,
      right_buf = right_buf,
      left_relpath = "a.txt",
      right_relpath = "a.txt",
    }
    package.loaded["diffbandit"] = { get_session = function() return snapshot end }
  end)

  after_each(function()
    package.loaded["diffbandit"] = nil
  end)

  local function left_map()
    return vim.api.nvim_buf_call(left_buf, function()
      return vim.fn.maparg("<leader>da", "n", false, true)
    end)
  end

  it("on_session_open attaches, sets keymaps, and refreshes", function()
    hooks.on_session_open(snapshot)
    local att = session.get(1)
    assert.is_not_nil(att)
    assert.are.same("/repo", att.storage_scope)
    assert.is_not_nil(left_map().lhs)
  end)

  it("ignores non-diff sessions", function()
    hooks.on_session_open({ id = "m", tabpage = 2, kind = "merge", git_root = "/repo" })
    assert.is_nil(session.get(2))
  end)

  it("on_file_changed re-renders marks for the new file", function()
    hooks.on_session_open(snapshot)
    store.add("/repo", model.note("1", "a", "x", model.target_line("a.txt", "left", 1)))
    hooks.on_file_changed({ tabpage = 1 })
    assert.are.same(1, #vim.api.nvim_buf_get_extmarks(left_buf, marks.namespace(), 0, -1, {}))
  end)

  it("on_session_close detaches: clears keymaps, marks, and attachment", function()
    hooks.on_session_open(snapshot)
    store.add("/repo", model.note("1", "a", "x", model.target_line("a.txt", "left", 1)))
    hooks.on_file_changed({ tabpage = 1 })
    assert.are.same(1, #vim.api.nvim_buf_get_extmarks(left_buf, marks.namespace(), 0, -1, {}))

    hooks.on_session_close({ tabpage = 1 })
    assert.is_nil(session.get(1))
    assert.are.same(0, #vim.api.nvim_buf_get_extmarks(left_buf, marks.namespace(), 0, -1, {}))
    assert.is_nil(left_map().lhs)
  end)
end)
