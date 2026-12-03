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

describe("diffnotes.scope browser metadata", function()
  -- obligation: entity-fields.NoteScope
  -- obligation: entity-optional.NoteScope.branch_name
  -- obligation: surface-exposure.DiffNotesCommands
  it("exposes complete scope metadata for branch and detached reviews", function()
    local dir = temp_dir()
    init_repo(dir, "main")
    local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
    local res, err = scope.resolve(dir)

    assert.is_nil(err)
    assert.is_not_nil(res.key)
    assert.are.same(dir, res.project_root)
    assert.are.same("main", res.branch_name)
    assert.are.same(short, res.commit_sha)
    assert.are.same(short, res.short_sha)
    assert.is_false(res.pinned)

    git(dir, "checkout", "-q", "--detach", short)
    local detached, detach_err = scope.resolve(dir)
    assert.is_nil(detach_err)
    assert.is_nil(detached.branch_name)
    assert.are.same(short, detached.commit_sha)
    assert.are.same(short, detached.short_sha)
    assert.is_true(detached.pinned)
  end)
end)
