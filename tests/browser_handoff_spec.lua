local browser = require("diffnotes.browser")
local commands = require("diffnotes.commands")
local diff = require("diffnotes.diff")
local h = require("tests.browser_helpers")
local hooks = require("diffnotes.hooks")
local scope_mod = require("diffnotes.scope")
local session = require("diffnotes.session")
local store = require("diffnotes.store")

describe("diffnotes browser review opener handoff", function()
  local scope
  local opened
  local snapshots
  local originals
  local notifications

  local function open_engine_session()
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    local left = vim.api.nvim_create_buf(false, true)
    local right = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, right)
    local snapshot = {
      id = "engine-" .. tostring(tab),
      tabpage = tab,
      kind = "diff",
      git_root = "/repo",
      left_buf = left,
      right_buf = right,
      left_relpath = "a.lua",
      right_relpath = "a.lua",
    }
    snapshots[tab] = snapshot
    hooks.on_session_open(snapshot)
    return snapshot
  end

  before_each(function()
    browser.reset()
    session.reset()
    store.reset()
    snapshots = {}
    notifications = {}
    originals = {
      available = diff.available,
      open_worktree = diff.open_worktree,
      open_commit = diff.open_commit,
      git_root = scope_mod.git_root,
      resolve = scope_mod.resolve,
      for_commit = scope_mod.for_commit,
      notify = vim.notify,
      open_win = vim.api.nvim_open_win,
    }
    scope = h.scope("handoff-command")
    opened = assert(browser.open(scope, { h.note(scope, "a", 100) }, {
      load = function(_, callback)
        callback({}, nil)
      end,
      notify = function(message)
        notifications[#notifications + 1] = message
      end,
    }))
    vim.g.loaded_diffnotes = nil
    vim.cmd("runtime plugin/diffnotes.lua")
    package.loaded["diffbandit"] = {
      get_session = function(tab)
        return snapshots[tab or vim.api.nvim_get_current_tabpage()]
      end,
    }
    diff.available = function()
      return true
    end
    scope_mod.git_root = function()
      return "/repo"
    end
    scope_mod.resolve = function()
      return vim.deepcopy(scope)
    end
    scope_mod.for_commit = function()
      return vim.deepcopy(scope)
    end
    vim.notify = function(message)
      notifications[#notifications + 1] = message
    end
  end)

  after_each(function()
    diff.available = originals.available
    diff.open_worktree = originals.open_worktree
    diff.open_commit = originals.open_commit
    scope_mod.git_root = originals.git_root
    scope_mod.resolve = originals.resolve
    scope_mod.for_commit = originals.for_commit
    vim.notify = originals.notify
    vim.api.nvim_open_win = originals.open_win
    browser.reset()
    session.reset()
    store.reset()
    package.loaded["diffbandit"] = nil
    pcall(vim.api.nvim_del_user_command, "DiffNotes")
    vim.g.loaded_diffnotes = nil
    vim.cmd("silent! tabonly")
  end)

  it("hands off through explicit :DiffNotes open and clears the one-shot token", function()
    diff.open_worktree = open_engine_session
    vim.cmd("DiffNotes open")

    local current = browser.snapshot(scope)
    assert.is_false(current.state.home_visible)
    assert.are.same(1, #current.state.docks)
    assert.are.same(opened.list_buf, current.list_buf)
    assert.are.same(current.docks[1].list_win, vim.api.nvim_get_current_win())
    assert.is_nil(session.get_pending_handoff())
  end)

  it("creates a standalone home through bare :DiffNotes outside a review", function()
    browser.reset()
    vim.cmd("DiffNotes")

    local current = browser.snapshot(scope)
    assert.is_not_nil(current)
    assert.is_true(current.state.home_visible)
    assert.are.same({}, current.state.docks)
    assert.are.same(current.list_win, vim.api.nvim_get_current_win())
    assert.is_nil(session.get(vim.api.nvim_get_current_tabpage()))
  end)

  it("docks through bare :DiffNotes while preserving an existing home", function()
    local review = open_engine_session()
    vim.cmd("DiffNotes")

    local current = browser.snapshot(scope)
    assert.is_true(current.state.home_visible)
    assert.are.same(1, #current.state.docks)
    assert.are.same(review.tabpage, current.state.docks[1].review_tab)
    assert.are.same(opened.list_buf, current.list_buf)
  end)

  it("transfers a reopened home into a dock when no home was previously visible", function()
    browser.close(scope)
    local review = open_engine_session()
    vim.cmd("DiffNotes")

    local current = browser.snapshot(scope)
    assert.is_false(current.state.home_visible)
    assert.are.same(1, #current.state.docks)
    assert.are.same(review.tabpage, current.state.docks[1].review_tab)
  end)

  it("uses the same handoff path for revision openers", function()
    diff.open_commit = open_engine_session
    commands.commit("abc1234")

    local current = browser.snapshot(scope)
    assert.are.same(1, #current.state.docks)
    assert.is_false(current.state.home_visible)
    assert.are.same(current.docks[1].list_win, vim.api.nvim_get_current_win())
    assert.is_nil(session.get_pending_handoff())
  end)

  it("keeps home after a dock failure and does not leave a stale token", function()
    diff.open_worktree = open_engine_session
    vim.api.nvim_open_win = function()
      error("handoff window failed")
    end
    commands.open()

    local current = browser.snapshot(scope)
    assert.is_true(current.state.home_visible)
    assert.are.same({}, current.state.docks)
    assert.is_nil(session.get_pending_handoff())
    assert.is_not_nil(notifications[#notifications]:find("handoff window failed", 1, true))
  end)

  it("does not consume home for a review of a different project", function()
    local other = h.scope("other-scope")
    scope_mod.resolve = function()
      return vim.deepcopy(other)
    end
    diff.open_worktree = open_engine_session
    commands.open()

    assert.is_true(browser.snapshot(scope).state.home_visible)
    assert.are.same({}, browser.snapshot(scope).state.docks)
    assert.is_nil(browser.snapshot(other))
    assert.is_nil(session.get_pending_handoff())
  end)

  it("hands home to a review of the same project on another branch", function()
    local other_branch = vim.deepcopy(scope)
    other_branch.label = "feature"
    other_branch.branch_name = "feature"
    other_branch.commit_sha = "7777aaa"
    other_branch.short_sha = "7777aaa"
    other_branch.commit_oid = string.rep("7", 40)
    scope_mod.resolve = function()
      return vim.deepcopy(other_branch)
    end
    diff.open_worktree = open_engine_session
    commands.open()

    local current = browser.snapshot(scope)
    assert.is_false(current.state.home_visible)
    assert.are.same(1, #current.state.docks)
    assert.are.same(opened.list_buf, current.list_buf)
    assert.is_nil(session.get_pending_handoff())
    assert.are.same("feature", session.get(vim.api.nvim_get_current_tabpage()).scope_label)
  end)

  it("ignores stale session ids and revalidates through file and queue hooks", function()
    diff.open_worktree = open_engine_session
    commands.open()
    local tab = vim.api.nvim_get_current_tabpage()
    local attachment = session.get(tab)
    local dock = browser.snapshot(scope).docks[1]
    local generation = browser.snapshot(scope).state.generation
    vim.api.nvim_win_close(dock.list_win, true)

    hooks.on_file_changed({ tabpage = tab, id = "stale-session" })
    assert.are.same(dock.list_win, browser.snapshot(scope).docks[1].list_win)
    assert.is_false(vim.api.nvim_win_is_valid(dock.list_win))
    hooks.on_session_close({ tabpage = tab, id = "stale-session" })
    assert.is_not_nil(session.get(tab))
    assert.are.same(1, #browser.snapshot(scope).state.docks)

    hooks.on_file_changed({ tabpage = tab, id = attachment.engine_session_id })
    local replacement = browser.snapshot(scope).docks[1].list_win
    assert.are_not.same(dock.list_win, replacement)
    assert.is_true(vim.api.nvim_win_is_valid(replacement))
    hooks.on_queue_changed({ tabpage = tab, id = attachment.engine_session_id })
    assert.are.same(replacement, browser.snapshot(scope).docks[1].list_win)
    assert.are.same(generation, browser.snapshot(scope).state.generation)

    hooks.on_session_close({ tabpage = tab, id = attachment.engine_session_id })
    assert.is_nil(session.get(tab))
    assert.are.same("open", browser.snapshot(scope).state.lifecycle)
    assert.are.same(generation, browser.snapshot(scope).state.generation)
    assert.are.same({}, browser.snapshot(scope).state.docks)
  end)
end)
