describe("diffnotes setup", function()
  it("loads as a table exposing setup()", function()
    local mod = require("diffnotes")
    assert.are.same("function", type(mod.setup))
  end)

  it("setup() twice registers no mappings or autocmds", function()
    local before_au = vim.tbl_count(vim.api.nvim_get_autocmds({}))
    local before_map = vim.tbl_count(vim.api.nvim_buf_get_keymap(0, "n"))

    local mod = require("diffnotes")
    assert.are.same(mod, mod.setup({}))
    mod.setup({})

    local after_au = vim.tbl_count(vim.api.nvim_get_autocmds({}))
    local after_map = vim.tbl_count(vim.api.nvim_buf_get_keymap(0, "n"))

    assert.are.same(before_au, after_au)
    assert.are.same(before_map, after_map)
  end)
end)
