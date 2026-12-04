local browser = require("hunknotes.browser")
local h = require("tests.browser_helpers")

local DOCK = { dock = true }

describe("hunknotes.browser docks", function()
  -- obligation: rule-success.OpeningReviewFromBrowser
  -- obligation: rule-entity-creation.OpeningReviewFromBrowser.1
  -- obligation: entity-fields.ReviewDock
  -- obligation: entity-relationship.NotesBrowser.docks
  -- obligation: derived.NotesBrowser.is_docked
  it("moves the home presence into one dock when a review opens from the browser", function()
    local state = h.open(h.scope())
    assert.is_false(state.is_docked)
    local result, err = browser.transition(state, { kind = "review_opened", review_tab = "tab-1", config = DOCK })

    assert.is_nil(err)
    assert.is_false(result.state.home_visible)
    assert.is_true(result.state.is_docked)
    assert.are.same(1, #result.state.docks)
    assert.are.same(state.scope.key, result.state.docks[1].browser)
    assert.are.same("tab-1", result.state.docks[1].review_tab)
  end)

  -- obligation: rule-failure.OpeningReviewFromBrowser.1
  -- obligation: rule-failure.OpeningReviewFromBrowser.2
  -- obligation: rule-failure.OpeningReviewFromBrowser.3
  it("rejects review handoff for closed, disabled, or already-docked states", function()
    local state = h.open(h.scope())
    h.reject(state, { kind = "review_opened", review_tab = "tab-1", config = { dock = false } })
    local docked = browser.transition(state, { kind = "review_opened", review_tab = "tab-1", config = DOCK }).state
    h.reject(docked, { kind = "review_opened", review_tab = "tab-1", config = DOCK })
    state.lifecycle = "closed"
    h.reject(state, { kind = "review_opened", review_tab = "tab-2", config = DOCK })
  end)

  -- obligation: rule-success.DockingBrowserToReview
  -- obligation: rule-entity-creation.DockingBrowserToReview.1
  it("docks explicitly without closing the home browser", function()
    local state = h.open(h.scope())
    local result, err = browser.transition(state, { kind = "dock", review_tab = "tab-1", config = DOCK })
    assert.is_nil(err)
    assert.is_true(result.state.home_visible)
    assert.are.same("tab-1", result.state.docks[1].review_tab)
  end)

  -- obligation: rule-failure.DockingBrowserToReview.1
  -- obligation: rule-failure.DockingBrowserToReview.2
  -- obligation: rule-failure.DockingBrowserToReview.3
  -- obligation: invariant.OneDockPerReviewTab
  it("enforces dock lifecycle, configuration, and review-tab uniqueness", function()
    local state = h.open(h.scope())
    h.reject(state, { kind = "dock", review_tab = "tab-1", config = { dock = false } })
    local docked = browser.transition(state, { kind = "dock", review_tab = "tab-1", config = DOCK }).state
    h.reject(docked, { kind = "dock", review_tab = "tab-1", config = DOCK })
    state.lifecycle = "closed"
    h.reject(state, { kind = "dock", review_tab = "tab-2", config = DOCK })
  end)

  -- obligation: rule-success.RevalidatingReviewDock
  -- obligation: rule-failure.RevalidatingReviewDock.1
  -- obligation: surface-provides.DiffEngineClient
  it("revalidates an existing dock after engine window churn", function()
    local state = h.open(h.scope())
    local docked = browser.transition(state, { kind = "dock", review_tab = "tab-1", config = DOCK }).state
    local result, err = browser.transition(docked, { kind = "review_window_changed", review_tab = "tab-1" })
    assert.is_nil(err)
    assert.are.same(1, #h.effects(result, "revalidate_dock"))
    h.reject(docked, { kind = "review_window_changed", review_tab = "missing" })
  end)

  -- obligation: rule-success.ClosingReviewPreservesNotesBrowser
  -- obligation: rule-failure.ClosingReviewPreservesNotesBrowser.1
  -- obligation: surface-actor.DiffEngineClient
  -- obligation: surface-actor.NotesBrowserView
  it("lets the engine detach only its dock while author notes and drafts survive", function()
    local scope = h.scope()
    local note = h.note(scope, "a", 100)
    local state = h.open(scope, { note })
    state.draft = { browser = scope.key, body = "keep me" }
    local docked = browser.transition(state, { kind = "dock", review_tab = "tab-1", config = DOCK }).state

    local result, err = browser.transition(docked, { kind = "review_closed", review_tab = "tab-1" })
    assert.is_nil(err)
    assert.are.same("open", result.state.lifecycle)
    assert.are.same({ note }, result.state.ordered_notes)
    assert.are.same("keep me", result.state.draft.body)
    assert.are.same({}, result.state.docks)
    h.reject(docked, { kind = "review_closed", review_tab = "missing" })
  end)
end)

describe("hunknotes.browser dock disposal", function()
  -- obligation: rule-success.ClosingNotesBrowser
  -- obligation: rule-success.DisposingNotesBrowser
  -- obligation: entity-relationship.NotesBrowser.draft
  it("uses one disposal path to invalidate callbacks and cascade-close drafts and docks", function()
    local scope = h.scope()
    local state = h.open(scope)
    state.draft = { browser = scope.key, body = "draft" }
    local docked = browser.transition(state, { kind = "dock", review_tab = "tab-1", config = DOCK }).state
    local result, err = browser.transition(docked, { kind = "close" })

    assert.is_nil(err)
    assert.are.same("closed", result.state.lifecycle)
    assert.are.same(docked.generation + 1, result.state.generation)
    assert.is_false(result.state.home_visible)
    assert.is_false(result.state.list_has_focus)
    assert.is_nil(result.state.pending_follow)
    assert.is_nil(result.state.follow_due_at)
    assert.is_nil(result.state.draft)
    assert.are.same({}, result.state.docks)
    assert.are.same(1, #h.effects(result, "disposed"))
  end)
end)
