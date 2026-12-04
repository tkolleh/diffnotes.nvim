describe("hunknotes setup", function()
  local function group_count()
    local ok, list = pcall(vim.api.nvim_get_autocmds, { group = "HunkNotes" })
    if not ok then
      return 0
    end
    return vim.tbl_count(list)
  end

  it("loads as a table exposing setup()", function()
    local mod = require("hunknotes")
    assert.are.same("function", type(mod.setup))
  end)

  it("registers no autocmds until setup()", function()
    assert.are.same(0, group_count())
  end)

  it("setup() is idempotent (no duplicate autocmds)", function()
    local mod = require("hunknotes")
    mod.setup({})
    local once = group_count()
    assert.is_true(once > 0)

    mod.setup({})
    assert.are.same(once, group_count())
  end)

  it("defines the HunkNotesMark highlight group", function()
    require("hunknotes").setup({})
    local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = "HunkNotesMark", link = false })
    assert.is_true(ok)
    assert.is_not_nil(hl)
  end)
end)
