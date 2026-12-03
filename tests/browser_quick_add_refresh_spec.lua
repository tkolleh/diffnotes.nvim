local browser = require("diffnotes.browser")
local h = require("tests.browser_helpers")
local marks = require("diffnotes.marks")
local notes = require("diffnotes.notes")
local session = require("diffnotes.session")
local storage = require("diffnotes.storage")
local store = require("diffnotes.store")

describe("diffnotes quick-add refreshes an open browser", function()
  local scope
  local left_buf, right_buf, snapshot

  before_each(function()
    browser.reset()
    session.reset()
    store.reset()
    marks.reset()

    left_buf = vim.api.nvim_create_buf(false, true)
    right_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, { "a1", "a2", "a3" })
    vim.api.nvim_buf_set_lines(right_buf, 0, -1, false, { "b1", "b2", "b3" })

    snapshot = {
      id = "quick-add-review",
      tabpage = 1,
      kind = "diff",
      git_root = "/repo",
      left_buf = left_buf,
      right_buf = right_buf,
      left_relpath = "old/name.lua",
      right_relpath = "new/name.lua",
      left_path = "/repo/old/name.lua",
      right_path = "/repo/new/name.lua",
    }
    package.loaded["diffbandit"] = { get_session = function() return snapshot end }

    scope = h.scope("quick-add")
    session.capture(1, snapshot, scope)
    assert(store.add(scope.key, h.note(scope, "seeded", 100)))
  end)

  after_each(function()
    browser.reset()
    session.reset()
    store.reset()
    marks.reset()
    storage.clear(scope.key)
    package.loaded["diffbandit"] = nil
  end)

  local function focus_left(line)
    vim.api.nvim_win_set_buf(0, left_buf)
    vim.api.nvim_win_set_cursor(0, { line or 1, 0 })
  end

  -- The load adapter mirrors browser_clear_command_spec: each invocation is a
  -- durable reload, so the counter proves the refresh never reloads.
  local function open_browser(loads)
    return assert(browser.open(scope, store.for_project(scope.key), {
      load = function(_, callback)
        loads[1] = loads[1] + 1
        callback(store.for_project(scope.key), nil)
      end,
    }))
  end

  -- obligation: rule-success.QuickAddingNote
  -- obligation: rule-success.RefreshingOpenBrowsers
  it("quick-add through notes.add immediately re-projects the open browser without reload", function()
    focus_left(2)
    local review_win = vim.api.nvim_get_current_win()
    local loads = { 0 }
    local opened = open_browser(loads)
    assert.are.same(1, #browser.snapshot(scope).state.ordered_notes)

    -- Quick-add from the real diff pane while the browser stays open.
    vim.api.nvim_set_current_win(review_win)
    vim.api.nvim_win_set_cursor(review_win, { 2, 0 })
    local note, err = notes.add(1, "quick", { author = "alice" })
    assert.is_nil(err)
    assert.is_not_nil(note)

    assert.are.same(2, store.count(scope.key))
    local projected = browser.snapshot(scope).state.ordered_notes
    assert.are.same(2, #projected)
    assert.are.same(note.id, projected[1].id) -- recency: the fresh note leads
    assert.are.same("seeded", projected[2].id)
    assert.are.same(1, loads[1]) -- the projection came from the cache, not a reload

    local lines = vim.api.nvim_buf_get_lines(opened.list_buf, 0, -1, false)
    assert.are.same("DiffNotes (2)", lines[1])
    assert.is_not_nil(lines[2]:find("quick", 1, true))
    assert.are.same(3, #lines)
  end)

  it("keeps every subsequent quick-add visible immediately", function()
    focus_left(1)
    local review_win = vim.api.nvim_get_current_win()
    local loads = { 0 }
    open_browser(loads)

    vim.api.nvim_set_current_win(review_win)
    local first, first_err = notes.add(1, "quick one", { author = "alice" })
    local second, second_err = notes.add(1, "quick two", { author = "bob" })
    assert.is_nil(first_err)
    assert.is_nil(second_err)

    assert.are.same(3, store.count(scope.key))
    local projected = browser.snapshot(scope).state.ordered_notes
    assert.are.same(3, #projected)
    local leaders = { projected[1].id, projected[2].id }
    assert.is_true(vim.tbl_contains(leaders, first.id))
    assert.is_true(vim.tbl_contains(leaders, second.id))
    assert.are.same("seeded", projected[3].id) -- the oldest note stays last
    assert.are.same(1, loads[1])
  end)

  it("is a safe no-op when no browser is open", function()
    local messages = {}
    local original_notify = vim.notify
    vim.notify = function(message, level)
      messages[#messages + 1] = { message = message, level = level }
    end
    focus_left(2)
    local note, err = notes.add(1, "solo", { author = "alice" })
    vim.notify = original_notify

    assert.is_nil(err)
    assert.is_not_nil(note)
    assert.are.same(2, store.count(scope.key))
    assert.is_nil(browser.snapshot(scope))
    assert.are.same({}, messages)
  end)

  it("is a safe no-op after the browser is closed", function()
    focus_left(1)
    local review_win = vim.api.nvim_get_current_win()
    assert(browser.open(scope, store.for_project(scope.key), {
      load = function(_, callback)
        callback(store.for_project(scope.key), nil)
      end,
    }))
    browser.close(scope)

    vim.api.nvim_set_current_win(review_win)
    local note, err = notes.add(1, "late", { author = "alice" })
    assert.is_nil(err)

    assert.are.same(2, store.count(scope.key))
    local closed = browser.snapshot(scope)
    assert.are.same("closed", closed.state.lifecycle)
    assert.are.same(1, #closed.state.ordered_notes) -- no projection for a closed browser
  end)
end)
