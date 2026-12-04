local session = require("hunknotes.session")

describe("hunknotes.session", function()
  before_each(function()
    session.reset()
  end)

  it("captures and returns a value copy", function()
    local snap = { id = "sess-1", git_root = "/repo", kind = "diff" }
    local att = session.capture(1, snap, { key = "proj-main", label = "main" })
    assert.are.same("sess-1", att.engine_session_id)
    assert.are.same("/repo", att.git_root)
    assert.are.same("proj-main", att.storage_scope)
    assert.are.same("main", att.scope_label)
    assert.are.same(1, att.generation)
  end)

  it("falls back to git_root as the scope when no scope is given", function()
    local att = session.capture(1, { id = "s", git_root = "/repo" })
    assert.are.same("/repo", att.storage_scope)
    assert.is_nil(att.scope_label)
  end)

  it("get returns nil when not attached", function()
    assert.is_nil(session.get(99))
  end)

  it("get returns a copy, not the live record", function()
    session.capture(1, { id = "s", git_root = "/r" })
    local att = session.get(1)
    att.storage_scope = "mutated"
    assert.are.same("/r", session.get(1).storage_scope)
  end)

  it("re-capture bumps the generation", function()
    session.capture(1, { id = "a", git_root = "/r" })
    assert.are.same(1, session.get(1).generation)
    session.capture(1, { id = "b", git_root = "/r" })
    assert.are.same(2, session.get(1).generation)
  end)

  it("is_current tracks the latest generation", function()
    session.capture(1, { id = "a", git_root = "/r" })
    assert.is_true(session.is_current(1, 1))
    session.capture(1, { id = "b", git_root = "/r" })
    assert.is_false(session.is_current(1, 1))
    assert.is_true(session.is_current(1, 2))
  end)

  it("detach clears the attachment", function()
    session.capture(1, { id = "a", git_root = "/r" })
    session.detach(1)
    assert.is_nil(session.get(1))
  end)

  it("attached_tabs lists attached tabpages deterministically", function()
    session.capture(3, { id = "b", git_root = "/r" })
    session.capture(1, { id = "a", git_root = "/r" })
    assert.are.same({ 1, 3 }, session.attached_tabs())
  end)

  it("captures complete scopes and returns independent value copies", function()
    local scope = {
      identity = "canonical",
      key = "canonical",
      label = "main",
      project_root = "/repo",
      branch_name = "main",
      commit_sha = "abc1234",
      short_sha = "abc1234",
      commit_oid = string.rep("a", 40),
      pinned = false,
    }
    local att = session.capture(1, { id = "s", git_root = "/repo" }, scope)
    scope.branch_name = "caller mutation"
    att.scope.branch_name = "attachment mutation"

    local current = session.get(1)
    assert.are.same("main", current.scope.branch_name)
    assert.are.same("canonical", current.scope.identity)
    assert.are.same("canonical", current.storage_scope)

    local preserved = session.get_scope("canonical")
    preserved.branch_name = "getter mutation"
    assert.are.same("main", session.get_scope("canonical").branch_name)
  end)

  it("preserves scopes across detach without exposing mutable registry values", function()
    local scope = { identity = "scope", key = "scope", label = "main", branch_name = "main" }
    session.capture(1, { id = "s", git_root = "/repo" }, scope)
    session.detach(1)

    assert.is_nil(session.get(1))
    assert.are.same("main", session.get_scope("scope").branch_name)
  end)

  it("does not reuse a generation after detach and reopen", function()
    local first = session.capture(1, { id = "old", git_root = "/r" })
    session.detach(1)
    assert.is_false(session.is_current(1, first.generation))

    local reopened = session.capture(1, { id = "new", git_root = "/r" })
    assert.are.same(first.generation + 1, reopened.generation)
    assert.is_false(session.is_current(1, first.generation))
    assert.is_true(session.is_current(1, reopened.generation))
  end)

  it("stages and consumes pending scopes as value copies", function()
    local scope = { identity = "scope", key = "scope", branch_name = "main" }
    session.set_pending_scope(scope)
    scope.branch_name = "changed"
    local pending = session.take_pending_scope()
    assert.are.same("main", pending.branch_name)
    assert.is_nil(session.take_pending_scope())
  end)

  it("reset clears everything", function()
    session.capture(1, { id = "a", git_root = "/r" })
    session.reset()
    assert.is_nil(session.get(1))
  end)
end)
