describe("diffnotes command diagnostics surface", function()
  local calls
  local notifications
  local original_notify

  before_each(function()
    calls = {}
    notifications = {}
    original_notify = vim.notify
    vim.notify = function(message, level)
      notifications[#notifications + 1] = { message = message, level = level }
    end

    package.loaded["diffnotes.commands"] = {
      browser = function() calls.browser = (calls.browser or 0) + 1 end,
      open = function() calls.open = (calls.open or 0) + 1 end,
      add = function(range) calls.add = { range = range } end,
      file = function() calls.file = (calls.file or 0) + 1 end,
      clear = function() calls.clear = (calls.clear or 0) + 1 end,
      diagnostics = function() calls.diagnostics = (calls.diagnostics or 0) + 1 end,
      list = function() calls.list = (calls.list or 0) + 1 end,
      export = function() calls.export = (calls.export or 0) + 1 end,
      close = function() calls.close = (calls.close or 0) + 1 end,
      commit = function(rev) calls.commit = rev end,
      range = function(base, tip) calls.range = { base, tip } end,
      merge_base = function(base, tip) calls.merge_base = { base, tip } end,
    }
    vim.g.loaded_diffnotes = nil
    vim.cmd("runtime plugin/diffnotes.lua")
  end)

  after_each(function()
    vim.notify = original_notify
    package.loaded["diffnotes.commands"] = nil
    vim.g.loaded_diffnotes = nil
    pcall(vim.api.nvim_del_user_command, "DiffNotes")
  end)

  -- obligation: rule-success.CheckingDiffNotesHealth
  it("routes diagnostics to the read-only health check", function()
    vim.cmd("DiffNotes diagnostics")
    assert.are.same(1, calls.diagnostics)
    assert.are.same({}, notifications)
  end)

  it("keeps add and file as quick-add commands", function()
    vim.cmd("DiffNotes add")
    vim.cmd("DiffNotes file")
    assert.is_not_nil(calls.add)
    assert.are.same(1, calls.file)
  end)

  it("leaves bare :DiffNotes on the legacy opener until the browser command stage", function()
    vim.cmd("DiffNotes")
    assert.are.same(1, calls.open)
    assert.is_nil(calls.browser)
  end)

  it("retains list until the browser command stage", function()
    vim.cmd("DiffNotes list")
    assert.are.same(1, calls.list)
    assert.are.same({}, notifications)
  end)
end)
