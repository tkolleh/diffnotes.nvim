local browser = require("hunknotes.browser")
local h = require("tests.browser_helpers")

describe("hunknotes.browser presentation", function()
  -- obligation: contract-signature.NoteListPresentation.order_notes
  it("orders by recency descending and id ascending without sinking resolved notes", function()
    local scope = h.scope()
    local older = h.note(scope, "b", 100)
    local newer = h.note(scope, "c", 200)
    local tie = h.note(scope, "a", 200)
    tie.resolved = true
    newer.modified_at = 300

    local ordered = browser.order_notes({ older, tie, newer })
    assert.are.same({ "c", "a", "b" }, vim.tbl_map(function(n) return n.id end, ordered))
  end)

  -- obligation: contract-signature.NoteListPresentation.row_text
  -- The contract's embedded @invariant TargetAndOriginRowFormat is verified
  -- through the row_text signature tests below.
  it("formats file, line, and range rows with the note's own origin sha and dotted truncation", function()
    local scope = h.scope()
    local line = h.note(scope, "line", 100)
    line.text = "a very long comment that cannot fit"
    local range = h.note(scope, "range", 100, require("hunknotes.model").target_range("a.lua", "right", 3, 8))
    local file = h.note(scope, "file", 100, require("hunknotes.model").target_file("a.lua"))

    assert.are.same("4 (3fe8d1w): a very lo...", browser.row_text(line, 25))
    assert.are.same("3-8 (3fe8d1w): note range", browser.row_text(range, 80))
    assert.are.same("- (3fe8d1w): note file", browser.row_text(file, 80))
  end)

  -- obligation: contract-signature.NoteListPresentation.row_text
  it("renders the documented ? fallback when a note has no origin sha", function()
    local scope = h.scope()
    local note = h.note(scope, "line", 100)
    note.commit_sha = nil
    note.branch_name = nil
    note.commit_oid = nil

    assert.are.same("4 (?): note line", browser.row_text(note, 80))
    local range = h.note(scope, "range", 100, require("hunknotes.model").target_range("a.lua", "right", 3, 8))
    range.commit_sha = nil
    assert.are.same("3-8 (?): note range", browser.row_text(range, 80))
    local file = h.note(scope, "file", 100, require("hunknotes.model").target_file("a.lua"))
    file.commit_sha = nil
    assert.are.same("- (?): note file", browser.row_text(file, 80))
  end)

  -- obligation: contract-signature.NoteListPresentation.row_text
  it("renders each note's own origin sha even when it differs from the viewer's review", function()
    local scope = h.scope()
    local note = h.note(scope, "line", 100)
    note.commit_sha = "aaaa111"
    note.branch_name = "feature"

    assert.are.same("4 (aaaa111): note line", browser.row_text(note, 80))
  end)

  -- obligation: contract-signature.NoteListPresentation.row_strikethrough
  it("strikes through exactly resolved rows", function()
    local note = h.note(h.scope(), "a", 100)
    assert.is_false(browser.row_strikethrough(note))
    note.resolved = true
    assert.is_true(browser.row_strikethrough(note))
  end)
end)

describe("hunknotes.browser opening and loading", function()
  -- obligation: rule-success.OpeningNotesBrowser
  -- obligation: rule-entity-creation.OpeningNotesBrowser.1
  -- obligation: rule-failure.ReopeningNotesBrowser.1
  -- obligation: rule-failure.FocusingOpenNotesBrowser.1
  -- obligation: entity-fields.NotesBrowser
  -- obligation: entity-optional.NotesBrowser.pending_follow
  -- obligation: entity-optional.NotesBrowser.follow_due_at
  -- obligation: entity-relationship.Project.browsers
  -- obligation: surface-exposure.NotesBrowserView
  it("creates the complete open state for a project and requests its persisted notes", function()
    local scope = h.scope()
    local note = h.note(scope, "a", 100)
    local state, result = h.open(scope, { note })

    assert.are.same(scope, state.scope)
    assert.are.same("open", state.lifecycle)
    assert.are.same(1, state.generation)
    assert.are.same({ note }, state.ordered_notes)
    assert.is_true(state.home_visible)
    assert.is_false(state.detail_visible)
    assert.is_true(state.list_has_focus)
    assert.is_false(state.follow_suppressed)
    assert.is_nil(state.pending_follow)
    assert.is_nil(state.follow_due_at)
    assert.is_nil(state.draft)
    assert.are.same({}, state.docks)
    assert.are.same(1, #h.effects(result, "load"))
  end)

  -- obligation: rule-failure.OpeningNotesBrowser.1
  -- obligation: rule-success.FocusingOpenNotesBrowser
  -- obligation: rule-failure.ReopeningNotesBrowser.2
  -- obligation: invariant.OneBrowserPerProject
  it("focuses an already-open project browser instead of creating or reloading it", function()
    local scope = h.scope()
    local state = h.open(scope)
    local result, err = browser.transition(state, { kind = "open", scope = scope, notes = {} })

    assert.is_nil(err)
    assert.are.same(state.generation, result.state.generation)
    assert.are.same(1, #h.effects(result, "focus"))
    assert.are.same(0, #h.effects(result, "load"))
  end)

  -- obligation: rule-success.ReopeningNotesBrowser
  -- obligation: rule-failure.FocusingOpenNotesBrowser.2
  it("reopens a closed project browser with a fresh generation and projection", function()
    local scope = h.scope()
    local state = h.open(scope)
    state.lifecycle = "closed"
    state.home_visible = false
    local note = h.note(scope, "new", 200)

    local result, err = browser.transition(state, { kind = "open", scope = scope, notes = { note } })
    assert.is_nil(err)
    assert.are.same("open", result.state.lifecycle)
    assert.are.same(state.generation + 1, result.state.generation)
    assert.is_true(result.state.home_visible)
    assert.are.same({ note }, result.state.ordered_notes)
    assert.are.same(1, #h.effects(result, "load"))
  end)

  -- obligation: rule-success.ApplyingLoadedNotes
  -- obligation: rule-success.RefreshingOpenBrowsers
  -- obligation: invariant.NotesBrowser.OpenBrowserRowsMatchProject
  it("applies loaded and changed notes as a complete project projection", function()
    local scope = h.scope()
    local state = h.open(scope)
    local older = h.note(scope, "b", 100)
    local newer = h.note(scope, "a", 200)

    local loaded, load_err = browser.transition(state, { kind = "loaded", notes = { older, newer } })
    assert.is_nil(load_err)
    assert.are.same({ "a", "b" }, vim.tbl_map(function(n) return n.id end, loaded.state.ordered_notes))

    local changed, change_err = browser.transition(loaded.state, { kind = "notes_changed", notes = { older } })
    assert.is_nil(change_err)
    assert.are.same({ "b" }, vim.tbl_map(function(n) return n.id end, changed.state.ordered_notes))
    for _, note in ipairs(changed.state.ordered_notes) do
      assert.are.same(scope.key, note.scope)
    end
  end)

  -- obligation: rule-success.ReloadingNotesBrowser
  it("requests a durable reload without treating cursor movement as a load", function()
    local state = h.open(h.scope())
    local result, err = browser.transition(state, { kind = "reload" })
    assert.is_nil(err)
    assert.are.same(1, #h.effects(result, "load"))
  end)

  -- obligation: rule-failure.ReloadingNotesBrowser.1
  it("rejects reload after disposal", function()
    local state = h.open(h.scope())
    state.lifecycle = "closed"
    h.reject(state, { kind = "reload" })
  end)

  -- obligation: rule-success.OpeningNotesBrowser
  it("opens a project scope without review origin metadata", function()
    local bare = { identity = "no-origin-project", key = "no-origin-project" }
    local state = h.open(bare)
    assert.are.same("open", state.lifecycle)
    assert.are.same("no-origin-project", state.scope.key)
  end)

  -- obligation: invariant.NotesBrowser.OpenBrowserRowsMatchProject
  it("accepts a same-project note whose origin branch and commit differ from the viewer's review", function()
    local scope = h.scope()
    local note = h.note(scope, "a", 100)
    note.branch_name = "feature"
    note.commit_sha = "aaaa111"
    note.commit_oid = string.rep("a", 40)

    local state = h.open(scope, { note })
    assert.are.same(1, #state.ordered_notes)
    assert.are.same("a", state.ordered_notes[1].id)
    assert.are.same("aaaa111", state.ordered_notes[1].commit_sha)
  end)

  -- obligation: rule-failure.OpeningNotesBrowser.1
  it("rejects a note that belongs to another project", function()
    local scope = h.scope()
    local foreign = h.note(h.scope("other-project"), "a", 100)
    local result, err = browser.transition(nil, {
      kind = "open",
      scope = scope,
      notes = { foreign },
    })
    assert.is_nil(result)
    assert.matches("belongs to project other%-project", err)
  end)
end)

describe("hunknotes.browser detail and help", function()
  -- obligation: rule-success.TogglingNoteDetail
  -- obligation: rule-failure.TogglingNoteDetail.1
  it("toggles detail only while open", function()
    local state = h.open(h.scope())
    local shown = browser.transition(state, { kind = "toggle_detail" })
    assert.is_true(shown.state.detail_visible)
    local hidden = browser.transition(shown.state, { kind = "toggle_detail" })
    assert.is_false(hidden.state.detail_visible)
    state.lifecycle = "closed"
    h.reject(state, { kind = "toggle_detail" })
  end)

  -- obligation: rule-success.ShowingLiveBrowserHelp
  -- obligation: rule-failure.ShowingLiveBrowserHelp.1
  it("shows live help only while open", function()
    local state = h.open(h.scope())
    local result, err = browser.transition(state, { kind = "help" })
    assert.is_nil(err)
    assert.are.same(1, #h.effects(result, "help"))
    state.lifecycle = "closed"
    h.reject(state, { kind = "help" })
  end)
end)

describe("hunknotes.browser disposal and scope reset", function()
  -- obligation: rule-failure.ClosingNotesBrowser.1
  -- obligation: rule-failure.DisposingNotesBrowser.1
  it("makes close and direct disposal idempotently reject an already-closed browser", function()
    local state = h.open(h.scope())
    state.lifecycle = "closed"
    h.reject(state, { kind = "close" })
    h.reject(state, { kind = "dispose" })
  end)

  -- obligation: rule-success.WipingOutNotesBrowserList
  -- obligation: rule-failure.WipingOutNotesBrowserList.1
  it("routes list wipeout through the same disposal path", function()
    local state = h.open(h.scope())
    local result, err = browser.transition(state, { kind = "wipeout" })
    assert.is_nil(err)
    assert.are.same("closed", result.state.lifecycle)
    state.lifecycle = "closed"
    h.reject(state, { kind = "wipeout" })
  end)

  -- obligation: rule-success.ClearingConfirmedProject
  it("clears only confirmed project notes while preserving the browser and project identity", function()
    local scope = h.scope()
    local note = h.note(scope, "a", 100)
    local state = h.open(scope, { note })
    local result, err = browser.transition(state, { kind = "clear_confirmed" })

    assert.is_nil(err)
    assert.are.same(scope, result.state.scope)
    assert.are.same("open", result.state.lifecycle)
    assert.are.same({}, result.state.ordered_notes)
    assert.are.same(1, #h.effects(result, "scope_reset"))
    assert.are.same(1, #h.effects(result, "notes_changed"))
  end)
end)
