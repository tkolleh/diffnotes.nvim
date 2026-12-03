local browser = require("diffnotes.browser")
local h = require("tests.browser_helpers")

local function open_with_note()
  local scope = h.scope()
  local note = h.note(scope, "existing", 100)
  local state = h.open(scope, { note })
  return state, note, scope
end

local function compose_at_note(state, note)
  local result, err = browser.transition(state, { kind = "compose_at_note", note = note })
  assert.is_nil(err)
  return result.state
end

local function compose_edit(state, note)
  local result, err = browser.transition(state, { kind = "edit", note = note })
  assert.is_nil(err)
  return result.state
end

describe("diffnotes compose drafts", function()
  -- obligation: rule-success.StartingComposeAtNote
  -- obligation: rule-entity-creation.StartingComposeAtNote.1
  -- obligation: entity-fields.ComposeDraft
  -- obligation: entity-optional.ComposeDraft.editing_note
  it("starts an empty add draft at the selected note's exact target", function()
    local state, note, scope = open_with_note()
    local result, err = browser.transition(state, { kind = "compose_at_note", note = note })

    assert.is_nil(err)
    assert.are.same(scope.key, result.state.draft.browser)
    assert.are.same(note.target, result.state.draft.anchor)
    assert.is_nil(result.state.draft.editing_note)
    assert.are.same("", result.state.draft.body)
    assert.are.same(1, #h.effects(result, "compose_focus"))
  end)

  -- obligation: rule-failure.StartingComposeAtNote.1
  -- obligation: rule-failure.StartingComposeAtNote.2
  -- obligation: rule-failure.StartingComposeAtNote.3
  it("rejects note-anchored compose for closed, foreign-scope, or already-composing states", function()
    local state, note = open_with_note()
    h.reject(state, { kind = "compose_at_note", note = h.note(h.scope("scope-b"), "other", 100) })

    local drafting = compose_at_note(state, note)
    h.reject(drafting, { kind = "compose_at_note", note = note })

    state.lifecycle = "closed"
    h.reject(state, { kind = "compose_at_note", note = note })
  end)

  -- obligation: rule-success.StartingComposeAtDiffCursor
  -- obligation: rule-entity-creation.StartingComposeAtDiffCursor.1
  it("captures a diff-cursor target before focusing an empty add draft", function()
    local state = h.open(h.scope())
    local target = require("diffnotes.model").target_range("b.lua", "right", 8, 3)
    local result, err = browser.transition(state, { kind = "compose_at_cursor", target = target })

    assert.is_nil(err)
    assert.are.same(target, result.state.draft.anchor)
    assert.is_nil(result.state.draft.editing_note)
    assert.are.same("", result.state.draft.body)
    assert.are.same(1, #h.effects(result, "compose_focus"))
  end)

  -- obligation: rule-failure.StartingComposeAtDiffCursor.1
  -- obligation: rule-failure.StartingComposeAtDiffCursor.2
  it("rejects diff-cursor compose when closed or already composing", function()
    local state, note = open_with_note()
    local target = require("diffnotes.model").target_file("a.lua")
    local drafting = compose_at_note(state, note)
    h.reject(drafting, { kind = "compose_at_cursor", target = target })
    state.lifecycle = "closed"
    h.reject(state, { kind = "compose_at_cursor", target = target })
  end)

  -- obligation: rule-success.StartingNoteEdit
  -- obligation: rule-entity-creation.StartingNoteEdit.1
  -- obligation: invariant.ComposeDraft.EditDraftRetainsNoteProjectAndAnchor
  it("loads the full body for edit while retaining note identity, scope, and target", function()
    local state, note, scope = open_with_note()
    note.text = "first line\nsecond line"
    local result, err = browser.transition(state, { kind = "edit", note = note })

    assert.is_nil(err)
    assert.are.same(note, result.state.draft.editing_note)
    assert.are.same("first line\nsecond line", result.state.draft.body)
    assert.are.same(note.target, result.state.draft.anchor)
    assert.are.same(scope.key, result.state.draft.browser)
  end)

  -- obligation: rule-failure.StartingNoteEdit.1
  -- obligation: rule-failure.StartingNoteEdit.2
  -- obligation: rule-failure.StartingNoteEdit.3
  it("rejects edit for closed, foreign-scope, or already-composing states", function()
    local state, note = open_with_note()
    h.reject(state, { kind = "edit", note = h.note(h.scope("scope-b"), "other", 100) })
    local drafting = compose_at_note(state, note)
    h.reject(drafting, { kind = "edit", note = note })
    state.lifecycle = "closed"
    h.reject(state, { kind = "edit", note = note })
  end)

  -- obligation: rule-success.CancellingCompose
  it("cancels a draft without changing its source note", function()
    local state, note = open_with_note()
    local drafting = compose_edit(state, note)
    drafting.draft.body = "discard me"
    local result, err = browser.transition(drafting, { kind = "cancel" })

    assert.is_nil(err)
    assert.is_nil(result.state.draft)
    assert.are.same(note.text, result.state.ordered_notes[1].text)
    assert.are.same(1, #h.effects(result, "compose_cancelled"))
  end)

  -- obligation: rule-failure.CancellingCompose.1
  it("rejects cancellation through a different browser draft owner", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    drafting.draft.browser = "another-browser"
    h.reject(drafting, { kind = "cancel" })
  end)
end)

describe("diffnotes compose save", function()
  -- obligation: rule-success.SavingNewDraft
  -- obligation: entity-fields.Note
  -- obligation: entity-optional.Note.modified_at
  it("persists a complete new note, removes the draft, and refreshes recency order", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    drafting.draft.body = "new body"
    local result, err = browser.transition(drafting, {
      kind = "save_new", note_id = "new-id", author = "alice", now = 300, generation = drafting.generation,
    })

    assert.is_nil(err)
    assert.is_nil(result.state.draft)
    assert.are.same("new-id", result.state.ordered_notes[1].id)
    assert.are.same(state.scope.key, result.state.ordered_notes[1].scope)
    assert.are.same(note.target, result.state.ordered_notes[1].target)
    assert.are.same("alice", result.state.ordered_notes[1].author)
    assert.are.same("new body", result.state.ordered_notes[1].text)
    assert.are.same(300, result.state.ordered_notes[1].created_at)
    assert.is_nil(result.state.ordered_notes[1].modified_at)
    assert.is_false(result.state.ordered_notes[1].resolved)
    assert.are.same(1, #h.effects(result, "note_saved"))
    assert.are.same(1, #h.effects(result, "notes_changed"))
  end)

  -- obligation: rule-failure.SavingNewDraft.1
  it("rejects a new-note save after browser disposal", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    drafting.draft.body = "new"
    drafting.lifecycle = "closed"
    h.reject(drafting, { kind = "save_new", note_id = "new", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingNewDraft.2
  it("rejects a new-note save through a different draft owner", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    drafting.draft.body = "new"
    drafting.draft.browser = "another-browser"
    h.reject(drafting, { kind = "save_new", note_id = "new", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingNewDraft.3
  it("rejects the new-note path for an edit draft", function()
    local state, note = open_with_note()
    local drafting = compose_edit(state, note)
    h.reject(drafting, { kind = "save_new", note_id = "new", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingNewDraft.4
  it("rejects an empty new-note body", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    h.reject(drafting, { kind = "save_new", note_id = "new", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingNewDraft.5
  it("rejects a stale new-note completion", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    drafting.draft.body = "new"
    h.reject(drafting, { kind = "save_new", note_id = "new", generation = drafting.generation - 1 })
  end)

  -- obligation: invariant.NoteIdIsUnique
  it("rejects a duplicate note id without replacing the existing note", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    drafting.draft.body = "impostor"
    h.reject(drafting, {
      kind = "save_new", note_id = note.id, author = "alice", now = 300, generation = drafting.generation,
    })
    assert.are.same("note existing", note.text)
  end)

  -- obligation: rule-success.SavingEditedDraft
  -- obligation: invariant.Note.ModificationDoesNotPrecedeCreation
  it("updates only body and modification time for an edit", function()
    local state, note = open_with_note()
    local drafting = compose_edit(state, note)
    drafting.draft.body = "edited body"
    local result, err = browser.transition(drafting, {
      kind = "save_edit", now = 400, generation = drafting.generation,
    })

    assert.is_nil(err)
    assert.is_nil(result.state.draft)
    assert.are.same(note.id, result.state.ordered_notes[1].id)
    assert.are.same("edited body", result.state.ordered_notes[1].text)
    assert.are.same(note.created_at, result.state.ordered_notes[1].created_at)
    assert.are.same(400, result.state.ordered_notes[1].modified_at)
    assert.are.same(note.target, result.state.ordered_notes[1].target)
    assert.are.same(1, #h.effects(result, "note_saved"))
  end)

  -- obligation: rule-failure.SavingEditedDraft.1
  it("rejects an edit save after browser disposal", function()
    local state, note = open_with_note()
    local drafting = compose_edit(state, note)
    drafting.draft.body = "edited"
    drafting.lifecycle = "closed"
    h.reject(drafting, { kind = "save_edit", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingEditedDraft.2
  it("rejects an edit save through a different draft owner", function()
    local state, note = open_with_note()
    local drafting = compose_edit(state, note)
    drafting.draft.body = "edited"
    drafting.draft.browser = "another-browser"
    h.reject(drafting, { kind = "save_edit", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingEditedDraft.3
  it("rejects the edit path for an add draft", function()
    local state, note = open_with_note()
    local drafting = compose_at_note(state, note)
    drafting.draft.body = "new"
    h.reject(drafting, { kind = "save_edit", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingEditedDraft.4
  it("rejects an empty edit body", function()
    local state, note = open_with_note()
    local drafting = compose_edit(state, note)
    drafting.draft.body = ""
    h.reject(drafting, { kind = "save_edit", generation = drafting.generation })
  end)

  -- obligation: rule-failure.SavingEditedDraft.5
  it("rejects a stale edit completion", function()
    local state, note = open_with_note()
    local drafting = compose_edit(state, note)
    drafting.draft.body = "edited"
    h.reject(drafting, { kind = "save_edit", generation = drafting.generation - 1 })
  end)
end)

describe("diffnotes delete and resolve", function()
  -- obligation: rule-success.RequestingNoteDeletion
  it("requests confirmation before deleting a selected note", function()
    local state, note = open_with_note()
    local result, err = browser.transition(state, { kind = "request_delete", note = note })
    assert.is_nil(err)
    assert.are.same(note, h.effects(result, "confirm_delete")[1].note)
    assert.are.same(1, #result.state.ordered_notes)
  end)

  -- obligation: rule-failure.RequestingNoteDeletion.1
  -- obligation: rule-failure.RequestingNoteDeletion.2
  it("rejects delete confirmation requests for closed or foreign-scope notes", function()
    local state, note = open_with_note()
    h.reject(state, { kind = "request_delete", note = h.note(h.scope("scope-b"), "other", 100) })
    state.lifecycle = "closed"
    h.reject(state, { kind = "request_delete", note = note })
  end)

  -- obligation: rule-success.DeletingConfirmedNote
  it("deletes only the confirmed note and refreshes the list", function()
    local scope = h.scope()
    local selected = h.note(scope, "selected", 200)
    local sibling = h.note(scope, "sibling", 100)
    local state = h.open(scope, { selected, sibling })
    local result, err = browser.transition(state, {
      kind = "delete", note = selected, generation = state.generation,
    })

    assert.is_nil(err)
    assert.are.same({ "sibling" }, vim.tbl_map(function(n) return n.id end, result.state.ordered_notes))
    assert.are.same(1, #h.effects(result, "notes_changed"))
  end)

  -- obligation: rule-failure.DeletingConfirmedNote.1
  -- obligation: rule-failure.DeletingConfirmedNote.2
  -- obligation: rule-failure.DeletingConfirmedNote.3
  it("rejects confirmed deletion for closed, foreign-scope, or stale requests", function()
    local state, note = open_with_note()
    h.reject(state, { kind = "delete", note = h.note(h.scope("scope-b"), "other", 100), generation = state.generation })
    h.reject(state, { kind = "delete", note = note, generation = state.generation - 1 })
    state.lifecycle = "closed"
    h.reject(state, { kind = "delete", note = note, generation = state.generation })
  end)

  -- obligation: rule-success.TogglingNoteResolved
  it("toggles resolved state and records modification time without sinking the row", function()
    local state, note = open_with_note()
    local resolved, err = browser.transition(state, {
      kind = "resolve", note = note, now = 500, generation = state.generation,
    })
    assert.is_nil(err)
    assert.is_true(resolved.state.ordered_notes[1].resolved)
    assert.are.same(500, resolved.state.ordered_notes[1].modified_at)

    local unresolved, unresolve_err = browser.transition(resolved.state, {
      kind = "resolve", note = resolved.state.ordered_notes[1], now = 600, generation = state.generation,
    })
    assert.is_nil(unresolve_err)
    assert.is_false(unresolved.state.ordered_notes[1].resolved)
    assert.are.same(600, unresolved.state.ordered_notes[1].modified_at)
  end)

  -- obligation: rule-failure.TogglingNoteResolved.1
  -- obligation: rule-failure.TogglingNoteResolved.2
  -- obligation: rule-failure.TogglingNoteResolved.3
  it("rejects resolve for closed, foreign-scope, or stale requests", function()
    local state, note = open_with_note()
    h.reject(state, { kind = "resolve", note = h.note(h.scope("scope-b"), "other", 100), generation = state.generation })
    h.reject(state, { kind = "resolve", note = note, generation = state.generation - 1 })
    state.lifecycle = "closed"
    h.reject(state, { kind = "resolve", note = note, generation = state.generation })
  end)
end)
