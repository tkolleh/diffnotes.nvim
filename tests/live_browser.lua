-- live_browser.lua — Stage 3 browser against real Git, DuckDB, and DiffBandit.
--
--   DIFFBANDIT_DIR=/path/to/diffbandit.nvim nvim --headless -u NONE -i NONE \
--     -l tests/live_browser.lua

local diffbandit_dir = os.getenv("DIFFBANDIT_DIR")
if not diffbandit_dir then
  error("DIFFBANDIT_DIR is required")
end

local repo_root = vim.fn.getcwd()
vim.opt.rtp:prepend(repo_root)
vim.opt.rtp:prepend(diffbandit_dir)
vim.env.DIFFNOTES_DATA_DIR = vim.fn.tempname()

local failed = 0
local function ok(condition, message)
  if condition then
    print("  ok  " .. message)
  else
    failed = failed + 1
    print("FAIL  " .. message)
  end
end

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
local function git(...)
  local args = { "git", "-C", tmp }
  for _, arg in ipairs({ ... }) do
    args[#args + 1] = arg
  end
  vim.fn.system(args)
end
local file = io.open(tmp .. "/a.txt", "w")
file:write("a1\na2\na3\n")
file:close()
git("init", "-q")
git("add", ".")
git("-c", "user.email=t@t", "-c", "user.name=t", "-c", "commit.gpgsign=false",
  "commit", "-q", "-m", "init")
file = io.open(tmp .. "/a.txt", "w")
file:write("a1\nA2 changed\na3\n")
file:close()
vim.fn.chdir(tmp)

require("diffnotes").setup({})
local browser = require("diffnotes.browser")
local diff = require("diffnotes.diff")
local keyhelp = require("diffnotes.util.keyhelp")
local model = require("diffnotes.model")
local notes = require("diffnotes.notes")
local session = require("diffnotes.session")
local storage = require("diffnotes.storage")
local store = require("diffnotes.store")

local function invoke(buf, lhs)
  local callback = vim.api.nvim_buf_call(buf, function()
    local mapping = vim.fn.maparg(lhs, "n", false, true)
    assert(mapping.callback, "missing live mapping " .. lhs)
    return mapping.callback
  end)
  return callback()
end

local function save_compose(opened, lines)
  vim.api.nvim_set_current_win(opened.compose_win)
  vim.api.nvim_buf_set_lines(opened.compose_buf, 0, -1, false, lines)
  vim.cmd("write")
  vim.wait(20)
end

local function focus_diff(tabpage, bufnr, line)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    if vim.api.nvim_win_get_buf(win) == bufnr then
      vim.api.nvim_set_current_win(win)
      vim.api.nvim_win_set_cursor(win, { line, 0 })
      return win
    end
  end
  local visible = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    visible[#visible + 1] = { win = win, buf = vim.api.nvim_win_get_buf(win) }
  end
  local current = diff.get_session(tabpage)
  error("live diff pane is not visible: " .. vim.inspect({
    wanted = bufnr,
    current_left = current and current.left_buf,
    current_right = current and current.right_buf,
    windows = visible,
  }))
end

local function select_note(opened, scope, note_id)
  for index, value in ipairs(browser.snapshot(scope).state.ordered_notes) do
    if value.id == note_id then
      vim.api.nvim_set_current_win(opened.list_win)
      vim.api.nvim_win_set_cursor(opened.list_win, { index + 1, 0 })
      return true
    end
  end
  return false
end

local function find_note(list, note_id)
  for _, value in ipairs(list) do
    if value.id == note_id then
      return value
    end
  end
  return nil
end

local _, open_err = diff.open_worktree()
ok(open_err == nil, "real review opens: " .. tostring(open_err))
local tab = vim.api.nvim_get_current_tabpage()
local attachment = session.get(tab)
ok(attachment and attachment.scope ~= nil, "canonical scope was captured")
if not attachment or not attachment.scope then
  error("live browser requires a captured scope")
end
local scope = attachment.scope
local snapshot = diff.get_session(tab)
vim.api.nvim_set_current_buf(snapshot.left_buf)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
local note, note_err = notes.add(tab, "live resolved note", { author = "tester" })
ok(note ~= nil, "note persists in the real review: " .. tostring(note_err))
if not note then
  error("live browser requires a note")
end
local resolved = store.resolve(scope.key, note.id, true, os.time())
ok(resolved ~= nil and resolved.resolved == true, "resolved state persists before browser open")

local opened, browser_err = browser.open(scope, nil, {
  context = { tabpage = tab, engine_session_id = attachment.engine_session_id },
})
ok(opened ~= nil, "browser opens in the real review: " .. tostring(browser_err))
if not opened then
  error("live browser could not open")
end
ok(vim.api.nvim_buf_is_valid(opened.list_buf), "list buffer is valid")
ok(vim.api.nvim_buf_is_valid(opened.compose_buf), "compose buffer is valid")
ok(vim.api.nvim_win_is_valid(opened.list_win), "list split is valid")
ok(vim.api.nvim_win_is_valid(opened.compose_win), "compose split is valid")
ok(vim.api.nvim_get_option_value("modifiable", { buf = opened.list_buf }) == false,
  "list is read-only")
ok(vim.api.nvim_get_option_value("modifiable", { buf = opened.compose_buf }) == true,
  "compose is modifiable")
ok(opened.context and opened.context.tabpage == tab, "diff context is captured with the runtime")

local lines = vim.api.nvim_buf_get_lines(opened.list_buf, 0, -1, false)
ok(lines[1] == "DiffNotes (1)", "header owns row 1")
ok(lines[2] and lines[2]:find(scope.short_sha, 1, true) ~= nil,
  "row uses captured scope short SHA: " .. vim.inspect({ row = lines[2], sha = scope.short_sha }))
vim.api.nvim_win_set_cursor(opened.list_win, { 2, 0 })
local selected = browser.selected_note(scope, opened.list_win)
ok(selected and selected.id == note.id, "row N+1 selects the persisted note")

local resolved_mark = false
for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(opened.list_buf, opened.ns, 0, -1, { details = true })) do
  if mark[2] == 1 and mark[4] and mark[4].hl_group == "DiffNotesResolved" then
    resolved_mark = mark[4].end_col == #lines[2]
  end
end
ok(resolved_mark, "resolved row has a byte-correct whole-row extmark")

local _, help_err = browser.dispatch(scope, { kind = "help" })
ok(help_err == nil and keyhelp.is_open(), "live keyhelp opens from actual browser mappings")
keyhelp.close()

-- Engine layout churn can replace pane buffers while the browser splits open.
-- Re-read the public snapshot and refresh the captured source before cursor tests.
snapshot = diff.get_session(tab)
opened = assert(browser.open(scope, nil, {
  context = {
    tabpage = tab,
    engine_session_id = attachment.engine_session_id,
    bufnr = snapshot.left_buf,
  },
}))

-- i on an existing row must retain that target even when the diff cursor moved.
assert(select_note(opened, scope, note.id))
focus_diff(tab, snapshot.left_buf, 1)
vim.api.nvim_set_current_win(opened.list_win)
invoke(opened.list_buf, "i")
local drafting = browser.snapshot(scope)
ok(drafting.state.draft and vim.deep_equal(drafting.state.draft.anchor, note.target),
  "i on a note reuses its exact target")
invoke(opened.compose_buf, "<Esc>")
ok(browser.snapshot(scope).state.draft == nil and store.count(scope.key) == 1,
  "compose cancel performs no durable write")

-- With no note under the cursor, i captures the real left-pane cursor target.
focus_diff(tab, snapshot.left_buf, 2)
vim.api.nvim_set_current_win(opened.list_win)
vim.api.nvim_win_set_cursor(opened.list_win, { 1, 0 })
invoke(opened.list_buf, "i")
drafting = browser.snapshot(scope)
ok(drafting.state.draft and vim.deep_equal(drafting.state.draft.anchor,
  model.target_line("a.txt", "left", 2)), "i on a non-note row captures the diff target before focus")
save_compose(opened, { "browser added", "second line" })
local added
for _, value in ipairs(store.for_scope(scope.key)) do
  if value.text == "browser added\nsecond line" then
    added = value
  end
end
ok(added ~= nil and store.count(scope.key) == 2, ":w saves a multiline browser draft")
if not added then
  error("live browser requires the compose-added note")
end

-- Edit keeps identity/target and persists the complete replacement body.
assert(select_note(opened, scope, added.id))
invoke(opened.list_buf, "e")
ok(browser.snapshot(scope).state.draft.body == added.text, "e loads the full multiline body")
save_compose(opened, { "edited first", "edited second" })
local persisted_added = find_note(storage.select_all(scope.key), added.id)
ok(persisted_added ~= nil and persisted_added.text == "edited first\nedited second"
  and persisted_added.modified_at ~= nil and persisted_added.created_at == added.created_at
  and vim.deep_equal(persisted_added.target, added.target), "multiline edit persists only body and modified_at")

-- Confirmation No and Yes both exercise the real d mapping.
opened = assert(browser.open(scope, nil, { confirm = function() return 1 end }))
assert(select_note(opened, scope, added.id))
invoke(opened.list_buf, "d")
ok(find_note(store.for_scope(scope.key), added.id) ~= nil, "delete confirmation No preserves the note")
opened = assert(browser.open(scope, nil, { confirm = function() return 2 end }))
assert(select_note(opened, scope, added.id))
invoke(opened.list_buf, "d")
ok(find_note(store.for_scope(scope.key), added.id) == nil, "delete confirmation Yes removes only the selected id")

-- Detail contains real content, and manual jump focuses the actual left window.
assert(select_note(opened, scope, note.id))
invoke(opened.list_buf, "p")
local detailed = browser.snapshot(scope)
local detail_text = detailed.detail_buf and table.concat(
  vim.api.nvim_buf_get_lines(detailed.detail_buf, 0, -1, false), "\n") or ""
ok(detailed.detail_buf ~= nil and detail_text:find("live resolved note", 1, true) ~= nil,
  "p opens real selected-note detail content")
invoke(opened.list_buf, "p")
assert(select_note(opened, scope, note.id))
invoke(opened.list_buf, "<CR>")
ok(vim.api.nvim_get_current_buf() == snapshot.left_buf
  and vim.api.nvim_win_get_cursor(0)[1] == 2
  and vim.api.nvim_win_get_buf(opened.list_win) == opened.list_buf
  and browser.snapshot(scope).state.follow_suppressed == false,
  "<CR> lands on the actual side/line and preserves the list buffer")

-- A stale target reports failure without moving the list or rewriting its line.
local stale = assert(notes.add_target(scope.key, "stale live note",
  model.target_line("a.txt", "left", 99), { author = "tester" }))
assert(browser.dispatch(scope, {
  kind = "notes_changed",
  notes = store.for_scope(scope.key),
  generation = browser.snapshot(scope).state.generation,
}))
assert(select_note(opened, scope, stale.id))
local stale_row = vim.api.nvim_win_get_cursor(opened.list_win)[1]
invoke(opened.list_buf, "<CR>")
ok(vim.api.nvim_get_current_win() == opened.list_win
  and vim.api.nvim_win_get_cursor(opened.list_win)[1] == stale_row
  and find_note(store.for_scope(scope.key), stale.id).target.line == 99
  and browser.snapshot(scope).state.follow_suppressed == false,
  "stale jump preserves list focus/cursor and the stored target")
assert(select_note(opened, scope, stale.id))
invoke(opened.list_buf, "d")
ok(find_note(store.for_scope(scope.key), stale.id) == nil, "stale fixture is deleted after the jump check")

-- Inject one failed adapter call into the live UI; the draft and cache survive.
opened = assert(browser.open(scope, nil, {
  add_target = function()
    return nil, "live injected add failure"
  end,
}))
assert(select_note(opened, scope, note.id))
invoke(opened.list_buf, "i")
save_compose(opened, { "must remain a draft" })
ok(browser.snapshot(scope).state.draft ~= nil and store.count(scope.key) == 1
  and vim.api.nvim_buf_get_lines(opened.compose_buf, 0, -1, false)[1] == "must remain a draft",
  "failed durable save preserves the live draft and cache")
invoke(opened.compose_buf, "<Esc>")
opened = browser.snapshot(scope)

local first_generation = opened.state.generation
local closed = browser.close(scope)
ok(closed and closed.state.generation == first_generation + 1, "close advances the browser generation")
ok(diff.get_session(tab) ~= nil, "browser close preserves the real review")
ok(not vim.api.nvim_buf_is_valid(opened.compose_buf), "close wipes the compose buffer")

local reopened, reopen_err = browser.open(scope)
ok(reopened ~= nil, "browser reopens from the same scope: " .. tostring(reopen_err))
if reopened then
  ok(reopened.state.generation == first_generation + 2, "reopen retains monotonic generation state")
  ok(reopened.state.ordered_notes[1] and reopened.state.ordered_notes[1].id == note.id,
    "reopen reloads the persisted note")
  browser.close(scope)
end

browser.reset()
if failed > 0 then
  error("live browser failed: " .. failed .. " check(s)")
end
print("LIVE BROWSER PASS")
