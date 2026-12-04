local browser = require("diffnotes.browser")
local h = require("tests.browser_helpers")

describe("diffnotes.browser jump", function()
  -- obligation: rule-success.JumpingToNote
  it("requests a jump to the selected anchor and suppresses recursive follow", function()
    local scope = h.scope()
    local note = h.note(scope, "a", 100)
    local state = h.open(scope, { note })
    local result, err = browser.transition(state, { kind = "jump", note = note })

    assert.is_nil(err)
    assert.is_true(result.state.follow_suppressed)
    assert.are.same(note.anchor or note.target, h.effects(result, "jump")[1].anchor)
  end)

  -- obligation: rule-failure.JumpingToNote.1
  -- obligation: rule-failure.JumpingToNote.2
  -- obligation: surface-provides.NotesBrowserView
  it("rejects jumps for a closed browser or a note from another project", function()
    local scope = h.scope()
    local note = h.note(scope, "a", 100)
    local state = h.open(scope, { note })
    h.reject(state, { kind = "jump", note = h.note(h.scope("scope-b"), "b", 100) })
    state.lifecycle = "closed"
    h.reject(state, { kind = "jump", note = note })
  end)

  -- obligation: rule-success.CompletingDiffJump
  -- obligation: rule-failure.CompletingDiffJump.1
  it("clears suppression only for a live browser completion", function()
    local state = h.open(h.scope())
    state.follow_suppressed = true
    local result, err = browser.transition(state, { kind = "jump_completed" })
    assert.is_nil(err)
    assert.is_false(result.state.follow_suppressed)
    state.lifecycle = "closed"
    h.reject(state, { kind = "jump_completed" })
  end)
end)
