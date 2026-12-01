local session = require("diffnotes.session")

describe("diffnotes.session", function()
  before_each(function()
    session.reset()
  end)

  it("captures and returns a value copy", function()
    local snap = { id = "sess-1", git_root = "/repo", kind = "diff" }
    local att = session.capture(1, snap)
    assert.are.same("sess-1", att.engine_session_id)
    assert.are.same("/repo", att.storage_scope)
    assert.are.same(1, att.generation)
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

  it("attached_tabs lists attached tabpages", function()
    session.capture(1, { id = "a", git_root = "/r" })
    session.capture(3, { id = "b", git_root = "/r" })
    assert.are.same({ 1, 3 }, session.attached_tabs())
  end)

  it("reset clears everything", function()
    session.capture(1, { id = "a", git_root = "/r" })
    session.reset()
    assert.is_nil(session.get(1))
  end)
end)
