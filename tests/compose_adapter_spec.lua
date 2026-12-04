local compose = require("diffnotes.compose")

describe("diffnotes.compose buffer adapter", function()
  it("roundtrips multiline and trailing-newline bodies", function()
    local buf = vim.api.nvim_create_buf(false, true)
    for _, body in ipairs({ "", "first\nsecond", "first\nsecond\n" }) do
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, compose.lines(body))
      assert.are.same(body, compose.body(buf))
    end
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("reports an invalid buffer instead of returning a plausible body", function()
    local body, err = compose.body(999999)
    assert.is_nil(body)
    assert.are.same("compose buffer is invalid", err)
  end)
end)
