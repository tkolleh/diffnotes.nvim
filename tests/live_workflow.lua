-- live_workflow.lua — live integration: real DiffBandit + diffnotes, headless.
--
--   DIFFBANDIT_DIR=/path/to/diffbandit.nvim nvim --headless -u NONE -i NONE \
--     -l tests/live_workflow.lua

local diffbandit_dir = os.getenv("DIFFBANDIT_DIR")
if not diffbandit_dir then
  error("DIFFBANDIT_DIR is required")
end

local repo_root = vim.fn.getcwd()
vim.opt.rtp:prepend(repo_root)
vim.opt.rtp:prepend(diffbandit_dir)

-- Isolate persistence from the real data dir.
vim.env.DIFFNOTES_DATA_DIR = vim.fn.tempname()

local failed = 0
local function ok(cond, msg)
  if cond then
    print("  ok  " .. msg)
  else
    failed = failed + 1
    print("FAIL  " .. msg)
  end
end

-- 1. Fixture: a temp git repo with two modified files (working-tree diff).
local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
local function sh(cmd)
  vim.fn.system(cmd)
end
local function write(path, lines)
  local f = io.open(tmp .. "/" .. path, "w")
  f:write(table.concat(lines, "\n") .. "\n")
  f:close()
end
write("a.txt", { "a1", "a2", "a3" })
write("b.txt", { "b1", "b2", "b3" })
sh(string.format("git -C %s init -q", tmp))
sh(string.format("git -C %s add .", tmp))
sh(string.format("git -C %s -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -q -m init", tmp))
write("a.txt", { "a1", "A2 changed", "a3" })
write("b.txt", { "b1", "B2 changed", "b3" })
vim.fn.chdir(tmp)

-- 2. Setup diffnotes and open a worktree diff through the adapter.
require("diffnotes").setup({})
local diff = require("diffnotes.diff")
local notes = require("diffnotes.notes")
local session = require("diffnotes.session")
local store = require("diffnotes.store")
local marks = require("diffnotes.marks")

local _, oerr = diff.open_worktree()
ok(oerr == nil, "open_worktree succeeds: " .. tostring(oerr))

local tab = vim.api.nvim_get_current_tabpage()
local snap = diff.get_session(tab)
ok(snap ~= nil, "engine snapshot exists")
ok(snap and snap.kind == "diff", "session kind is diff")
ok(snap and vim.api.nvim_buf_is_valid(snap.left_buf), "left_buf is valid")
ok(snap and vim.api.nvim_buf_is_valid(snap.right_buf), "right_buf is valid")
ok(session.get(tab) ~= nil, "diffnotes attached")
local scope = session.get(tab).storage_scope
local ns = marks.namespace()

-- 3. Add a left note.
vim.api.nvim_set_current_buf(snap.left_buf)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
local left, lerr = notes.add(tab, "left note", { author = "tester" })
ok(left ~= nil, "left note added: " .. tostring(lerr))
ok(left and left.target.side == "left", "left note side is left")
ok(#vim.api.nvim_buf_get_extmarks(snap.left_buf, ns, 0, -1, {}) == 1, "left mark on left pane")
ok(#vim.api.nvim_buf_get_extmarks(snap.right_buf, ns, 0, -1, {}) == 0, "no mark on right pane")

-- 4. Add a right note (renders independently on the right pane).
vim.api.nvim_set_current_buf(snap.right_buf)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
local right, rerr = notes.add(tab, "right note", { author = "tester" })
ok(right ~= nil, "right note added: " .. tostring(rerr))
ok(right and right.target.side == "right", "right note side is right")
ok(#vim.api.nvim_buf_get_extmarks(snap.left_buf, ns, 0, -1, {}) == 1, "left mark still present")
ok(#vim.api.nvim_buf_get_extmarks(snap.right_buf, ns, 0, -1, {}) == 1, "right mark on right pane")

-- 5. Adding from a non-diff-pane buffer is rejected.
local scratch = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(scratch)
local bad, berr = notes.add(tab, "nope", { author = "tester" })
ok(bad == nil and berr == "not on a diff pane", "panel/gutter add rejected: " .. tostring(berr))

-- 6. Switching files keeps notes and does not leak marks onto the other file.
local jumped = diff.jump_to_file(tab, "b.txt")
ok(jumped == true, "jump to b.txt succeeds")
ok(store.count(scope) == 2, "notes survive file switch")
local snap2 = diff.get_session(tab)
ok(snap2 and snap2.left_relpath == "b.txt", "session now shows b.txt")
ok(#vim.api.nvim_buf_get_extmarks(snap2.left_buf, ns, 0, -1, {}) == 0, "no leaked left mark on b.txt")
ok(#vim.api.nvim_buf_get_extmarks(snap2.right_buf, ns, 0, -1, {}) == 0, "no leaked right mark on b.txt")

-- 7. Milestone: write a left note, then list, jump to, and export it.
vim.api.nvim_set_current_buf(snap2.left_buf)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
local mnote, merr = notes.add(tab, "milestone note", { author = "tester" })
ok(mnote ~= nil, "milestone note added: " .. tostring(merr))
ok(mnote and mnote.target.path == "b.txt", "milestone note anchors to b.txt")
ok(mnote and mnote.target.side == "left", "milestone note side is left")

local list, listerr = notes.list(tab)
ok(list ~= nil and #list == 3, "list returns all notes: " .. tostring(listerr))

local jok, jerr = notes.jump(tab, mnote)
ok(jok == true, "jump to note succeeds: " .. tostring(jerr))
ok(vim.api.nvim_get_current_buf() == snap2.left_buf, "jump lands on the left pane")
ok(vim.api.nvim_win_get_cursor(0)[1] == 2, "jump lands on line 2")

local md, mderr = notes.export_markdown(tab)
ok(md ~= nil, "export succeeds: " .. tostring(mderr))
ok(md:find("b.txt", 1, true) ~= nil, "export includes the old path")
ok(md:find("left line 2", 1, true) ~= nil, "export includes side and line")
ok(md:find("milestone note", 1, true) ~= nil, "export includes the note text")

-- 8. Closing and reopening the same HEAD preserves the canonical scope and notes.
local closed = diff.close()
ok(closed == true, "review closes without deleting notes")
ok(session.get_scope(scope) ~= nil, "scope registry survives review close")
ok(store.count(scope) == 3, "note cache survives review close")

local _, reopen_err = diff.open_worktree()
ok(reopen_err == nil, "same-HEAD review reopens: " .. tostring(reopen_err))
local reopened_tab = vim.api.nvim_get_current_tabpage()
local reopened_att = session.get(reopened_tab)
ok(reopened_att ~= nil, "diffnotes reattaches after review close")
ok(reopened_att and reopened_att.storage_scope == scope, "reopen resolves the identical canonical scope")
local reopened_notes, reopened_list_err = notes.list(reopened_tab)
ok(reopened_list_err == nil and #reopened_notes == 3, "all notes are listed after close/reopen")
ok(reopened_notes and reopened_notes[1].scope == scope, "reloaded notes carry their canonical scope")

if failed > 0 then
  error("live workflow failed: " .. failed .. " check(s)")
end
print("LIVE WORKFLOW PASS")
