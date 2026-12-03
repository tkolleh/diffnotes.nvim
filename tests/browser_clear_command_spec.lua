local browser = require("diffnotes.browser")
local config = require("diffnotes.config")
local h = require("tests.browser_helpers")
local marks = require("diffnotes.marks")
local session = require("diffnotes.session")
local storage = require("diffnotes.storage")
local store = require("diffnotes.store")

describe("diffnotes clear command browser integration", function()
  local scope
  local note
  local opened
  local original_confirm
  local original_notify
  local original_refresh
  local notifications
  local prompts
  local refreshed_tabs

  before_each(function()
    browser.reset()
    session.reset()
    store.reset()
    marks.reset()
    config.merge({})
    scope = h.scope("clear-command")
    note = h.note(scope, "visible", 100)
    assert(store.add(scope.key, note))
    local tab = vim.api.nvim_get_current_tabpage()
    session.capture(tab, { id = "clear-review", git_root = "/repo", kind = "diff" }, scope)

    original_confirm = vim.fn.confirm
    original_notify = vim.notify
    original_refresh = marks.refresh
    notifications = {}
    prompts = {}
    refreshed_tabs = {}
    vim.fn.confirm = function(message, choices, default)
      prompts[#prompts + 1] = { message = message, choices = choices, default = default }
      return 2
    end
    vim.notify = function(message)
      notifications[#notifications + 1] = message
    end
    marks.refresh = function(tabpage)
      refreshed_tabs[#refreshed_tabs + 1] = tabpage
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
    marks.refresh = original_refresh
    pcall(vim.api.nvim_del_user_command, "DiffNotes")
    vim.g.loaded_diffnotes = nil
  end)

  local function open_browser(opts)
    opts = opts or {}
    return assert(browser.open(scope, store.for_project(scope.key), {
      load = function(_, callback)
        callback(store.for_project(scope.key), nil)
      end,
      clear_project = opts.clear_project,
      refresh_marks = opts.refresh_marks,
    }))
  end

  it("asks a project-wide confirm (default No) before any durable reset", function()
    opened = open_browser()
    vim.cmd("DiffNotes clear")

    assert.are.same(1, #prompts)
    assert.is_not_nil(prompts[1].message:find("every branch and commit", 1, true))
    assert.are.same("&No\n&Yes", prompts[1].choices)
    assert.are.same(1, prompts[1].default)
  end)

  it("performs one durable reset, refreshes marks, and clears the visible browser projection", function()
    local refreshes = 0
    opened = open_browser({
      refresh_marks = function()
        refreshes = refreshes + 1
      end,
    })
    vim.cmd("DiffNotes clear")

    assert.are.same(0, store.count(scope.key))
    assert.is_false(storage.exists(scope.key))
    assert.are.same({}, browser.snapshot(scope).state.ordered_notes)
    assert.are.same("No notes", vim.api.nvim_buf_get_lines(opened.list_buf, 1, 2, false)[1])
    assert.are.same(1, refreshes)
    assert.are.same({}, notifications)
  end)

  it("preserves durable and visible notes when the reset fails", function()
    local refreshes = 0
    opened = open_browser({
      clear_project = function()
        return nil, "injected clear failure"
      end,
      refresh_marks = function()
        refreshes = refreshes + 1
      end,
    })
    vim.cmd("DiffNotes clear")

    assert.are.same(1, store.count(scope.key))
    assert.is_true(storage.exists(scope.key))
    assert.are.same("visible", browser.snapshot(scope).state.ordered_notes[1].id)
    assert.are.same(1, #vim.api.nvim_buf_get_lines(opened.list_buf, 0, -1, false) - 1)
    assert.are.same(0, refreshes)
    assert.is_not_nil(notifications[#notifications]:find("injected clear failure", 1, true))
  end)

  it("clears without an open browser and refreshes project marks after the durable reset", function()
    vim.cmd("DiffNotes clear")

    assert.are.same(0, store.count(scope.key))
    assert.is_false(storage.exists(scope.key))
    assert.is_nil(browser.snapshot(scope))
    assert.are.same(1, #refreshed_tabs)
    assert.are.same({}, notifications)
  end)

  it("keeps notes when the project-wide confirm is declined", function()
    vim.fn.confirm = function(message, choices, default)
      prompts[#prompts + 1] = { message = message, choices = choices, default = default }
      return 1
    end
    opened = open_browser()
    vim.cmd("DiffNotes clear")

    assert.are.same(1, store.count(scope.key))
    assert.is_true(storage.exists(scope.key))
    assert.are.same("visible", browser.snapshot(scope).state.ordered_notes[1].id)
    assert.are.same({}, notifications)
  end)

  -- obligation: rule-success.ClearingConfirmedProject
  it("clears every branch-origin note of the project from the visible projection", function()
    local from_main = h.note(scope, "from-main", 100)
    from_main.branch_name = "main"
    from_main.commit_sha = "aaa1111"
    local from_feature = h.note(scope, "from-feature", 200)
    from_feature.branch_name = "feature"
    from_feature.commit_sha = "bbb2222"
    assert(store.add(scope.key, from_main))
    assert(store.add(scope.key, from_feature))
    assert.are.same(3, store.count(scope.key))

    opened = open_browser()
    assert.are.same(3, #browser.snapshot(scope).state.ordered_notes)

    vim.cmd("DiffNotes clear")

    -- One project-wide reset removes notes from both origins, durably and
    -- visibly, without regard to which branch is being viewed.
    assert.are.same(0, store.count(scope.key))
    assert.is_false(storage.exists(scope.key))
    assert.are.same({}, browser.snapshot(scope).state.ordered_notes)
    assert.are.same("No notes", vim.api.nvim_buf_get_lines(opened.list_buf, 1, 2, false)[1])
    assert.are.same({}, notifications)
  end)
end)
