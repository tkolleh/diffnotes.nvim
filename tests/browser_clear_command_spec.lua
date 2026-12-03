local browser = require("diffnotes.browser")
local config = require("diffnotes.config")
local h = require("tests.browser_helpers")
local session = require("diffnotes.session")
local storage = require("diffnotes.storage")
local store = require("diffnotes.store")

describe("diffnotes clear command browser integration", function()
  local scope
  local note
  local opened
  local original_confirm
  local original_notify
  local notifications

  before_each(function()
    browser.reset()
    session.reset()
    store.reset()
    config.merge({})
    scope = h.scope("clear-command")
    note = h.note(scope, "visible", 100)
    assert(store.add(scope.key, note))
    local tab = vim.api.nvim_get_current_tabpage()
    session.capture(tab, { id = "clear-review", git_root = "/repo", kind = "diff" }, scope)

    original_confirm = vim.fn.confirm
    original_notify = vim.notify
    notifications = {}
    vim.fn.confirm = function()
      return 2
    end
    vim.notify = function(message)
      notifications[#notifications + 1] = message
    end
    vim.g.loaded_diffnotes = nil
    vim.cmd("runtime plugin/diffnotes.lua")
  end)

  after_each(function()
    browser.reset()
    session.reset()
    store.reset()
    storage.clear(scope.key)
    vim.fn.confirm = original_confirm
    vim.notify = original_notify
    pcall(vim.api.nvim_del_user_command, "DiffNotes")
    vim.g.loaded_diffnotes = nil
  end)

  it("performs one durable reset and clears the visible browser projection", function()
    opened = assert(browser.open(scope, store.for_project(scope.key), {
      load = function(_, callback)
        callback(store.for_project(scope.key), nil)
      end,
    }))
    vim.cmd("DiffNotes clear")

    assert.are.same(0, store.count(scope.key))
    assert.is_false(storage.exists(scope.key))
    assert.are.same({}, browser.snapshot(scope).state.ordered_notes)
    assert.are.same("No notes", vim.api.nvim_buf_get_lines(opened.list_buf, 1, 2, false)[1])
    assert.are.same({}, notifications)
  end)

  it("preserves durable and visible notes when the reset fails", function()
    opened = assert(browser.open(scope, store.for_project(scope.key), {
      load = function(_, callback)
        callback(store.for_project(scope.key), nil)
      end,
      clear_project = function()
        return nil, "injected clear failure"
      end,
    }))
    vim.cmd("DiffNotes clear")

    assert.are.same(1, store.count(scope.key))
    assert.is_true(storage.exists(scope.key))
    assert.are.same("visible", browser.snapshot(scope).state.ordered_notes[1].id)
    assert.are.same(1, #vim.api.nvim_buf_get_lines(opened.list_buf, 0, -1, false) - 1)
    assert.is_not_nil(notifications[#notifications]:find("injected clear failure", 1, true))
  end)
end)
