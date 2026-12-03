local commands = require("diffnotes.commands")
local diff = require("diffnotes.diff")
local scope_mod = require("diffnotes.scope")
local session = require("diffnotes.session")

describe("diffnotes scoped review opening", function()
  local original_available
  local original_open_worktree
  local original_git_root
  local original_resolve
  local original_notify
  local notifications
  local test_scope

  before_each(function()
    original_available = diff.available
    original_open_worktree = diff.open_worktree
    original_git_root = scope_mod.git_root
    original_resolve = scope_mod.resolve
    original_notify = vim.notify

    session.reset()
    notifications = {}
    vim.notify = function(message, level)
      notifications[#notifications + 1] = { message = message, level = level }
    end
    test_scope = {
      identity = "abcdef123456",
      key = "abcdef123456",
      label = "main",
      project_root = "/repo",
      branch_name = "main",
      commit_sha = "abc1234",
      short_sha = "abc1234",
      commit_oid = string.rep("a", 40),
      pinned = false,
    }
    diff.available = function()
      return true
    end
    scope_mod.git_root = function()
      return "/repo"
    end
    scope_mod.resolve = function()
      return vim.deepcopy(test_scope)
    end
  end)

  after_each(function()
    diff.available = original_available
    diff.open_worktree = original_open_worktree
    scope_mod.git_root = original_git_root
    scope_mod.resolve = original_resolve
    vim.notify = original_notify
    session.reset()
  end)

  -- obligation: surface-exposure.DiffNotesCommands
  it("stages the complete worktree scope before the engine opens", function()
    local staged
    diff.open_worktree = function()
      staged = session.take_pending_scope()
      return { id = "session" }
    end

    commands.open()
    assert.are.same(test_scope, staged)
    assert.is_nil(session.take_pending_scope())
    assert.are.same({}, notifications)
  end)

  it("clears the staged worktree scope when the engine fails to open", function()
    local staged
    diff.open_worktree = function()
      staged = session.take_pending_scope()
      session.set_pending_scope(staged)
      return nil, "engine failed"
    end

    commands.open()
    assert.are.same(test_scope, staged)
    assert.is_nil(session.take_pending_scope())
    assert.are.same(1, #notifications)
    assert.matches("engine failed", notifications[1].message)
  end)

  it("reports scope resolution failures without opening or inventing an identity", function()
    scope_mod.resolve = function()
      return nil, "HEAD cannot be resolved"
    end
    local opened = false
    diff.open_worktree = function()
      opened = true
      return { id = "session" }
    end

    commands.open()
    assert.is_false(opened)
    assert.is_nil(session.take_pending_scope())
    assert.are.same(1, #notifications)
    assert.matches("HEAD cannot be resolved", notifications[1].message)
  end)
end)
