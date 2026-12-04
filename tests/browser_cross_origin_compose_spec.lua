-- browser_cross_origin_compose_spec.lua — one project runtime shared by two
-- review tabs with different branch origins.
--
-- Compose add/edit/delete/resolve in either dock updates the single shared
-- projection; each dock's adds stamp that dock's own review origin; a home
-- compose outside any review leaves origin absent. Covers the multi-dock /
-- one-runtime contract with differing origin fixtures.
--
--   obligation: rule-success.RefreshingOpenBrowsers
--   obligation: rule-success.SavingNewDraft
--   obligation: rule-success.SavingEditedDraft
--   obligation: rule-success.DeletingConfirmedNote
--   obligation: rule-success.TogglingNoteResolved

local browser = require("diffnotes.browser")
local config = require("diffnotes.config")
local h = require("tests.browser_helpers")
local model = require("diffnotes.model")
local session = require("diffnotes.session")
local store = require("diffnotes.store")

describe("diffnotes cross-origin compose across review tabs", function()
  local main
  local feature
  local snapshots
  local loads

  local function new_review(id, tab_scope)
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    local left = vim.api.nvim_create_buf(false, true)
    local right = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(left, 0, -1, false, { "a1", "a2", "a3", "a4" })
    vim.api.nvim_buf_set_lines(right, 0, -1, false, { "b1", "b2", "b3", "b4" })
    vim.api.nvim_win_set_buf(0, left)
    local snapshot = {
      id = id,
      tabpage = tab,
      kind = "diff",
      git_root = "/repo",
      left_buf = left,
      right_buf = right,
      left_relpath = "a.lua",
      right_relpath = "a.lua",
    }
    snapshots[tab] = snapshot
    session.capture(tab, snapshot, tab_scope)
    return tab
  end

  local function dock_for(tab)
    for _, dock in ipairs(browser.snapshot(main).docks) do
      if dock.review_tab == tab then
        return dock
      end
    end
    return nil
  end

  local function compose_in(tab, body)
    local dock = dock_for(tab)
    vim.api.nvim_set_current_win(dock.list_win)
    vim.api.nvim_win_set_cursor(dock.list_win, { 1, 0 })
    local drafted = assert(browser.dispatch(main, {
      kind = "compose_at_cursor",
      target = model.target_line("a.lua", "left", 4),
    }))
    local dock_compose = dock_for(tab).compose_win
    vim.api.nvim_set_current_win(dock_compose)
    vim.api.nvim_buf_set_lines(drafted.compose_buf, 0, -1, false, { body })
    vim.cmd("write")
    vim.wait(20)
  end

  local function select_in(tab, id)
    local dock = dock_for(tab)
    vim.api.nvim_set_current_win(dock.list_win)
    for row, note in ipairs(browser.snapshot(main).state.ordered_notes) do
      if note.id == id then
        vim.api.nvim_win_set_cursor(dock.list_win, { row + 1, 0 })
        return
      end
    end
    error("note not in projection: " .. tostring(id))
  end

  local function invoke(buf, lhs)
    return vim.api.nvim_buf_call(buf, function()
      local mapping = vim.fn.maparg(lhs, "n", false, true)
      assert.is_not_nil(mapping.callback)
      return mapping.callback()
    end)
  end

  local function dock_lines(tab)
    local dock = dock_for(tab)
    return table.concat(vim.api.nvim_buf_get_lines(
      vim.api.nvim_win_get_buf(dock.list_win), 0, -1, false), "\n")
  end

  before_each(function()
    browser.reset()
    session.reset()
    store.reset()
    config.merge({})
    snapshots = {}
    loads = { 0 }
    main = h.scope("cross-origin", "main")
    feature = h.scope("cross-origin", "feature")
    feature.commit_sha = "7777aaa"
    feature.short_sha = "7777aaa"
    feature.commit_oid = string.rep("7", 40)
    assert(browser.open(main, nil, {
      load = function(_, callback)
        loads[1] = loads[1] + 1
        callback(store.for_project("cross-origin"), nil)
      end,
    }))
  end)

  after_each(function()
    browser.reset()
    session.reset()
    store.reset()
    vim.cmd("silent! tabonly")
  end)

  it("docks two reviews into one runtime and stamps each dock's own origin", function()
    local tab1 = new_review("co-review-1", main)
    local tab2 = new_review("co-review-2", feature)
    assert(browser.dock(main, tab1))
    assert(browser.dock(feature, tab2))
    assert.are.same(2, #browser.snapshot(main).docks)

    compose_in(tab1, "from main dock")
    compose_in(tab2, "from feature dock")

    local notes = store.for_project("cross-origin")
    assert.are.same(2, #notes)
    local by_text = {}
    for _, note in ipairs(notes) do
      by_text[note.text] = note
    end
    assert.are.same("main", by_text["from main dock"].branch_name)
    assert.are.same("3fe8d1w", by_text["from main dock"].commit_sha)
    assert.are.same("feature", by_text["from feature dock"].branch_name)
    assert.are.same("7777aaa", by_text["from feature dock"].commit_sha)

    -- Both docks share one projection buffer content without a second load.
    assert.are.same(1, loads[1])
    assert.is_not_nil(dock_lines(tab1):find("from feature dock", 1, true))
    assert.is_not_nil(dock_lines(tab2):find("from main dock", 1, true))
  end)

  it("edits from one dock preserve origin and update the other dock's projection", function()
    local tab1 = new_review("co-edit-1", main)
    local tab2 = new_review("co-edit-2", feature)
    assert(browser.dock(main, tab1))
    assert(browser.dock(feature, tab2))

    compose_in(tab2, "feature note")
    local note = store.for_project("cross-origin")[1]
    select_in(tab1, note.id)
    local dock1 = dock_for(tab1)
    invoke(vim.api.nvim_win_get_buf(dock1.list_win), "e")
    local dock_compose = dock_for(tab1).compose_win
    vim.api.nvim_set_current_win(dock_compose)
    vim.api.nvim_buf_set_lines(browser.snapshot(main).compose_buf, 0, -1, false, { "edited from main dock" })
    vim.cmd("write")
    vim.wait(20)

    local persisted = store.for_project("cross-origin")[1]
    assert.are.same("edited from main dock", persisted.text)
    -- Edit preserves the feature origin written by the other dock.
    assert.are.same("feature", persisted.branch_name)
    assert.are.same("7777aaa", persisted.commit_sha)
    assert.is_not_nil(dock_lines(tab2):find("edited from main dock", 1, true))
  end)

  it("resolves from one dock and deletes from the other across the shared projection", function()
    local tab1 = new_review("co-rd-1", main)
    local tab2 = new_review("co-rd-2", feature)
    assert(browser.dock(main, tab1))
    assert(browser.dock(feature, tab2))

    compose_in(tab1, "resolve then delete me")
    local note = store.for_project("cross-origin")[1]

    select_in(tab2, note.id)
    local dock2 = dock_for(tab2)
    invoke(vim.api.nvim_win_get_buf(dock2.list_win), "<Space>")
    assert.is_true(store.for_project("cross-origin")[1].resolved)
    -- Resolved state never changes recency membership in either dock.
    assert.is_not_nil(dock_lines(tab1):find("resolve then delete me", 1, true))

    select_in(tab1, note.id)
    local dock1 = dock_for(tab1)
    local original_confirm = vim.fn.confirm
    vim.fn.confirm = function()
      return 2
    end
    invoke(vim.api.nvim_win_get_buf(dock1.list_win), "d")
    vim.fn.confirm = original_confirm

    assert.are.same(0, store.count("cross-origin"))
    assert.is_nil(dock_lines(tab2):find("resolve then delete me", 1, true))
  end)

  it("orders notes from different docks by the store recency order with no resolved sink", function()
    local tab1 = new_review("co-order-1", main)
    local tab2 = new_review("co-order-2", feature)
    assert(browser.dock(main, tab1))
    assert(browser.dock(feature, tab2))

    compose_in(tab1, "older cross-dock note")
    local older = store.for_project("cross-origin")[1]
    assert.is_not_nil(older)

    select_in(tab2, older.id)
    local dock2 = dock_for(tab2)
    invoke(vim.api.nvim_win_get_buf(dock2.list_win), "<Space>")
    assert.is_true(store.for_project("cross-origin")[1].resolved)

    compose_in(tab2, "newer cross-dock note")

    -- The shared projection mirrors the store's recency order (resolved notes
    -- never sink); precise timestamp ordering is covered by the store specs.
    local state = browser.snapshot(main).state
    local stored_ids = vim.tbl_map(function(note)
      return note.id
    end, store.for_project("cross-origin"))
    local projected_ids = vim.tbl_map(function(note)
      return note.id
    end, state.ordered_notes)
    assert.are.same(stored_ids, projected_ids)
    assert.are.same(2, #projected_ids)
    local by_id = {}
    for _, note in ipairs(state.ordered_notes) do
      by_id[note.id] = note
    end
    assert.is_true(by_id[older.id].resolved)
  end)
end)
