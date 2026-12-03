local scope = require("diffnotes.scope")

local function temp_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

--- Run `git -C <dir> ...` and return output and shell_error.
---@param dir string
---@param ... string
---@return string out
---@return number shell_error
local function git(dir, ...)
  local args = { "git", "-C", dir }
  for _, a in ipairs({ ... }) do
    args[#args + 1] = a
  end
  local out = vim.fn.system(args)
  return out, vim.v.shell_error
end

--- Initialize an empty git repo with a single empty commit on branch `branch`.
---@param dir string
---@param branch string
local function init_repo(dir, branch)
  git(dir, "init", "-q")
  git(dir, "-c", "commit.gpgsign=false", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "init")
  if branch ~= nil then
    git(dir, "checkout", "-q", "-b", branch)
  end
end

describe("diffnotes.scope origin metadata", function()
  it("exposes complete origin metadata for branch and detached reviews", function()
    local dir = temp_dir()
    init_repo(dir, "main")
    local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
    local oid = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
    local res, err = scope.resolve(dir)

    assert.is_nil(err)
    assert.is_not_nil(res.key)
    assert.are.same(res.key, res.identity)
    assert.are.same(scope.project_id(vim.uv.fs_realpath(dir)), res.key)
    assert.are.same(vim.uv.fs_realpath(dir), res.project_root)
    assert.are.same("main", res.label)
    assert.are.same("main", res.branch_name)
    assert.are.same(oid, res.commit_oid)
    assert.are.same(short, res.commit_sha)
    assert.are.same(short, res.short_sha)
    assert.is_false(res.pinned)

    git(dir, "checkout", "-q", "--detach", oid)
    local detached, detach_err = scope.resolve(dir)
    assert.is_nil(detach_err)
    assert.are.same(res.key, detached.key)
    assert.is_nil(detached.branch_name)
    assert.are.same(short, detached.commit_sha)
    assert.are.same(short, detached.short_sha)
    assert.is_true(detached.pinned)
  end)

  it("keeps origin metadata stable for revision scopes", function()
    local dir = temp_dir()
    init_repo(dir, "main")
    local oid = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
    local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")

    local committed, commit_err = scope.for_commit(dir, "HEAD")
    assert.is_nil(commit_err)
    assert.are.same(scope.project_id(vim.uv.fs_realpath(dir)), committed.key)
    assert.is_nil(committed.branch_name)
    assert.are.same(oid, committed.commit_oid)
    assert.are.same(short, committed.commit_sha)
    assert.are.same(short, committed.short_sha)
    assert.is_true(committed.pinned)
  end)
end)
