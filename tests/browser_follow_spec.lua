local browser = require("hunknotes.browser")
local h = require("tests.browser_helpers")

local FOLLOW = { follow = true, follow_debounce_ms = 150 }
local DOCK = { dock = true }

local function copy(value)
  return vim.deepcopy(value)
end

describe("hunknotes.browser follow", function()
  local function docked_with_note()
    local scope = h.scope()
    local note = h.note(scope, "a", 100)
    local state = h.open(scope, { note })
    local docked = browser.transition(state, { kind = "review_opened", review_tab = "tab-1", config = DOCK })
    return docked.state, note
  end

  -- obligation: rule-success.SchedulingBrowserFollow
  it("arms a cache-only follow using the injected clock and configured debounce", function()
    local state, note = docked_with_note()
    local result, err = browser.transition(state, {
      kind = "cursor_moved", note = note, now = 1000, config = FOLLOW,
    })

    assert.is_nil(err)
    assert.are.same(note, result.state.pending_follow)
    assert.are.same(1150, result.state.follow_due_at)
    h.no_effect(result)
  end)

  -- obligation: rule-failure.SchedulingBrowserFollow.1
  -- obligation: rule-failure.SchedulingBrowserFollow.2
  -- obligation: rule-failure.SchedulingBrowserFollow.3
  -- obligation: rule-failure.SchedulingBrowserFollow.4
  -- obligation: rule-failure.SchedulingBrowserFollow.5
  -- obligation: rule-failure.SchedulingBrowserFollow.6
  it("rejects follow scheduling whenever any dock, focus, config, lifecycle, or row guard fails", function()
    local docked, note = docked_with_note()
    local other = h.note(h.scope(), "other", 100)
    local cases = {}

    local closed = copy(docked)
    closed.lifecycle = "closed"
    cases[#cases + 1] = { closed, note, FOLLOW }

    cases[#cases + 1] = { copy(docked), note, { follow = false, follow_debounce_ms = 150 } }

    local home = copy(docked)
    home.docks = {}
    cases[#cases + 1] = { home, note, FOLLOW }

    local unfocused = copy(docked)
    unfocused.list_has_focus = false
    cases[#cases + 1] = { unfocused, note, FOLLOW }

    local suppressed = copy(docked)
    suppressed.follow_suppressed = true
    cases[#cases + 1] = { suppressed, note, FOLLOW }

    cases[#cases + 1] = { copy(docked), other, FOLLOW }

    for _, case in ipairs(cases) do
      h.reject(case[1], { kind = "cursor_moved", note = case[2], now = 1000, config = case[3] })
    end
  end)

  -- obligation: rule-success.FollowingBrowserSelection
  -- obligation: temporal.FollowingBrowserSelection
  it("fires at the deadline, never before, and does not re-fire", function()
    local state, note = docked_with_note()
    local scheduled = browser.transition(state, {
      kind = "cursor_moved", note = note, now = 1000, config = FOLLOW,
    }).state

    local early = browser.transition(scheduled, { kind = "follow_due", now = 1149, config = FOLLOW })
    assert.are.same(0, #h.effects(early, "jump"))

    local due = browser.transition(early.state, { kind = "follow_due", now = 1150, config = FOLLOW })
    assert.are.same(1, #h.effects(due, "jump"))
    assert.is_nil(due.state.pending_follow)
    assert.is_nil(due.state.follow_due_at)

    local again = browser.transition(due.state, { kind = "follow_due", now = 1200, config = FOLLOW })
    assert.are.same(0, #h.effects(again, "jump"))
  end)

  -- obligation: rule-failure.FollowingBrowserSelection.1
  -- obligation: rule-failure.FollowingBrowserSelection.2
  -- obligation: rule-failure.FollowingBrowserSelection.3
  -- obligation: rule-failure.FollowingBrowserSelection.4
  -- obligation: rule-failure.FollowingBrowserSelection.5
  -- obligation: rule-failure.FollowingBrowserSelection.6
  it("does not fire a due follow when any temporal precondition fails", function()
    local docked, note = docked_with_note()
    local scheduled = browser.transition(docked, {
      kind = "cursor_moved", note = note, now = 1000, config = FOLLOW,
    }).state
    local cases = {}

    local closed = copy(scheduled)
    closed.lifecycle = "closed"
    cases[#cases + 1] = { closed, FOLLOW }

    local empty = copy(scheduled)
    empty.pending_follow = nil
    cases[#cases + 1] = { empty, FOLLOW }

    cases[#cases + 1] = { copy(scheduled), { follow = false, follow_debounce_ms = 150 } }

    local home = copy(scheduled)
    home.docks = {}
    cases[#cases + 1] = { home, FOLLOW }

    local unfocused = copy(scheduled)
    unfocused.list_has_focus = false
    cases[#cases + 1] = { unfocused, FOLLOW }

    local suppressed = copy(scheduled)
    suppressed.follow_suppressed = true
    cases[#cases + 1] = { suppressed, FOLLOW }

    for _, case in ipairs(cases) do
      local result, err = browser.transition(case[1], { kind = "follow_due", now = 1150, config = case[2] })
      assert.is_nil(err)
      assert.are.same(0, #h.effects(result, "jump"))
    end
  end)
end)
