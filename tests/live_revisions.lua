-- live_revisions.lua — live integration: commit/range/merge-base review modes.
--
--   DIFFBANDIT_DIR=/path/to/diffbandit.nvim nvim --headless -u NONE -i NONE \
--     -l tests/live_revisions.lua

local diffbandit_dir = os.getenv("DIFFBANDIT_DIR")
if not diffbandit_dir then
  error("DIFFBANDIT_DIR is required")
end

local repo_root = vim.fn.getcwd()
vim.opt.rtp:prepend(repo_root)
vim.opt.rtp:prepend(diffbandit_dir)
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
local function has(list, v)
  for _, x in ipairs(list) do
    if x == v then
      return true
    end
  end
  return false
end

-- Fixture: a base commit, then branch A (a-only.txt) and branch B (b-only.txt).
local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
local function git(...)
  local args = { "git", "-C", tmp }
  for _, a in ipairs({ ... }) do
    args[#args + 1] = a
  end
  vim.fn.system(args)
end
local function write(path, lines)
  local f = io.open(tmp .. "/" .. path, "w")
  f:write(table.concat(lines, "\n") .. "\n")
  f:close()
end
local function rev_short(ref)
  return vim.fn.system({ "git", "-C", tmp, "rev-parse", "--short", ref }):gsub("%s+$", "")
end
local function rev_oid(ref)
  return vim.fn.system({ "git", "-C", tmp, "rev-parse", ref }):gsub("%s+$", "")
end

write("base.txt", { "base" })
git("init", "-q")
git("add", ".")
git("-c", "user.email=t@t", "-c", "user.name=t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "base")
local base_sha = rev_short("HEAD")
git("checkout", "-q", "-b", "A")
write("a-only.txt", { "a" })
git("add", "a-only.txt")
git("-c", "user.email=t@t", "-c", "user.name=t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "A")
local a_sha = rev_short("HEAD")
git("checkout", "-q", base_sha)
git("checkout", "-q", "-b", "B")
write("b-only.txt", { "b" })
git("add", "b-only.txt")
git("-c", "user.email=t@t", "-c", "user.name=t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "B")
local b_sha = rev_short("HEAD")
vim.fn.chdir(tmp)

require("diffnotes").setup({})
local diff = require("diffnotes.diff")
local model = require("diffnotes.model")
local notes = require("diffnotes.notes")
local session = require("diffnotes.session")
local scope_mod = require("diffnotes.scope")
local storage = require("diffnotes.storage")
local store = require("diffnotes.store")

local function open_review(resolve_scope, open_fn)
  local root, rerr = scope_mod.git_root(vim.fn.getcwd())
  ok(root ~= nil, "git root resolved: " .. tostring(rerr))
  local scope, serr = resolve_scope(root)
  ok(scope ~= nil, "scope resolved: " .. tostring(serr))
  session.set_pending_scope(scope)
  local _, oerr = open_fn()
  ok(oerr == nil, "review opened: " .. tostring(oerr))
  return scope
end

local function current_paths()
  local snap = diff.get_session(vim.api.nvim_get_current_tabpage())
  if not snap then
    return {}
  end
  local out = {}
  for _, f in ipairs(snap.files or {}) do
    out[#out + 1] = f.path
  end
  return out
end

-- 1. Direct range includes the base-only change.
local scope1 = open_review(
  function(root) return scope_mod.for_range(root, a_sha, b_sha) end,
  function() return diff.open_range(a_sha, b_sha) end)
local att1 = session.get(vim.api.nvim_get_current_tabpage())
ok(att1 and att1.storage_scope == scope1.key, "range scope captured (not the branch)")
ok(scope1.pinned == true and scope1.branch_name == nil, "range scope is pinned and revision-only")
ok(scope1.commit_oid == rev_oid(b_sha), "range identity uses the full resolved tip object id")
ok(scope1.commit_sha == b_sha and scope1.short_sha == b_sha, "range display uses the resolved tip short SHA")
ok(scope1.key == scope_mod.project_id(scope1.project_root), "range scope key is the project id of the canonical root")
local p1 = current_paths()
ok(has(p1, "a-only.txt"), "direct range includes a-only.txt (base-only change)")
ok(has(p1, "b-only.txt"), "direct range includes b-only.txt")

-- Project-shared visibility: a note added in one review mode carries its own
-- origin and is visible to every other mode of the same project.
local shared_note = notes.add_target(scope1.key, "range review note",
  model.target_file("base.txt"), {
    author = "tester",
    origin = { branch_name = nil, commit_oid = scope1.commit_oid, commit_sha = scope1.commit_sha },
  })
ok(shared_note ~= nil and shared_note.scope == scope1.key, "range review persists a project note")

-- 2. Merge-base excludes the base-only change.
diff.close()
local scope2 = open_review(
  function(root) return scope_mod.for_merge_base(root, a_sha, b_sha) end,
  function() return diff.open_merge_base(a_sha, b_sha) end)
ok(scope2.pinned == true and scope2.commit_sha == b_sha, "merge-base display uses the pinned tip short SHA")
ok(scope2.key == scope1.key, "merge-base shares the project key with the range review")
ok(scope2.commit_oid == rev_oid(b_sha), "merge-base origin keeps the full resolved tip object id")
ok(scope2.key:find("-", 1, true) == nil, "project key is the bare project id (no mode or object ids)")
ok(scope2.key == scope_mod.project_id(scope2.project_root), "merge-base scope key is the project id of the canonical root")
ok(scope2.branch_name == nil, "merge-base scope keeps a revision-only origin")
local p2 = current_paths()
ok(not has(p2, "a-only.txt"), "merge-base excludes a-only.txt")
ok(has(p2, "b-only.txt"), "merge-base includes b-only.txt")

local visible_in_merge_base
for _, value in ipairs(store.for_project(scope2.key)) do
  if value.id == shared_note.id then
    visible_in_merge_base = value
  end
end
ok(visible_in_merge_base ~= nil and visible_in_merge_base.commit_sha == b_sha
  and visible_in_merge_base.branch_name == nil
  and visible_in_merge_base.commit_oid == rev_oid(b_sha),
  "range review note is visible in the merge-base review with its own origin intact")

-- 3. Single commit shows only that commit's own change.
diff.close()
local scope3 = open_review(
  function(root) return scope_mod.for_commit(root, b_sha) end,
  function() return diff.open_commit(b_sha) end)
ok(scope3.pinned == true and scope3.commit_oid == rev_oid(b_sha), "single commit scope pins the full object id")
ok(scope3.key == scope1.key, "commit review shares the project key")
ok(scope3.commit_sha == b_sha and scope3.short_sha == b_sha, "single commit display uses its short SHA")
ok(scope3.key == scope_mod.project_id(scope3.project_root), "commit scope key is the project id of the canonical root")
ok(scope3.branch_name == nil, "commit scope keeps a revision-only origin")
local p3 = current_paths()
ok(has(p3, "b-only.txt"), "commit review shows the commit's own change")
ok(not has(p3, "a-only.txt"), "commit review excludes unrelated changes")

ok(storage.path_for(scope1.key) == storage.path_for(scope2.key)
  and storage.path_for(scope2.key) == storage.path_for(scope3.key),
  "every review mode resolves to the same project database file")

-- 4. Invalid ref is reported.
local root4 = scope_mod.git_root(vim.fn.getcwd())
local bad, baderr = scope_mod.for_commit(root4, "does-not-exist")
ok(bad == nil, "invalid ref scope fails")
ok(baderr ~= nil, "invalid ref error is non-empty")

if failed > 0 then
  error("live revisions failed: " .. failed .. " check(s)")
end
print("LIVE REVISIONS PASS")
