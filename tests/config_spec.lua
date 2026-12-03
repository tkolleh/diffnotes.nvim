local config = require("diffnotes.config")

describe("diffnotes.browser configuration", function()
  -- obligation: config-default.dock_enabled
  -- obligation: config-default.follow_enabled
  -- obligation: config-default.follow_debounce
  it("defaults to docking and 150 ms debounced follow", function()
    assert.is_true(config.defaults.browser.dock)
    assert.is_true(config.defaults.browser.follow)
    assert.are.same(150, config.defaults.browser.follow_debounce_ms)
  end)
end)
