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

describe("diffnotes.scope", function()
  describe("encode", function()
    it("encodes a slash to %2F", function()
      assert.are.same("feature%2Fa", scope.encode("feature/a"))
    end)

    it("leaves alphanumerics, dot, underscore, and hyphen unchanged", function()
      assert.are.same("Abc.123_xyz-9", scope.encode("Abc.123_xyz-9"))
    end)

    -- obligation: invariant.ScopeIdentityIsUnique
    it("distinguishes 'feature/a' from 'feature_a'", function()
      assert.are_not.same(scope.encode("feature/a"), scope.encode("feature_a"))
    end)

    it("uses uppercase hex and encodes a space", function()
      assert.are.same("a%20b", scope.encode("a b"))
    end)
  end)

  describe("project_id", function()
    it("is 12 stable lowercase hex chars", function()
      local id = scope.project_id("/some/root")
      assert.are.same(12, #id)
      assert.is_not_nil(id:match("^%x+$"))
      assert.are.same(id, scope.project_id("/some/root"))
    end)
  end)

  describe("resolve", function()
    it("keys a branch by its full resolved commit while retaining its label", function()
      local dir = temp_dir()
      init_repo(dir, "feature/a")
      local oid = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")

      local res, err = scope.resolve(dir)
      assert.is_nil(err)
      assert.is_not_nil(res)
      assert.are.same("feature/a", res.label)
      assert.are.same(scope.project_id(dir) .. "-worktree-" .. scope.encode("feature/a") .. "-" .. oid, res.key)
      assert.are.same(res.key, res.identity)
      assert.are.same(oid, res.commit_oid)

      local again, err2 = scope.resolve(dir)
      assert.is_nil(err2)
      assert.are.same(res.key, again.key)

      git(dir, "-c", "commit.gpgsign=false", "-c", "user.email=t@t", "-c", "user.name=t",
        "commit", "-q", "--allow-empty", "-m", "second")
      local moved = scope.resolve(dir)
      assert.are_not.same(res.key, moved.key)
      assert.are.same("feature/a", moved.branch_name)
    end)

    it("uses the short commit id for a detached HEAD", function()
      local dir = temp_dir()
      init_repo(dir)

      local sha = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      git(dir, "checkout", "-q", "--detach", sha)

      local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")

      local res, err = scope.resolve(dir)
      assert.is_nil(err)
      assert.is_not_nil(res)
      assert.are.same(short, res.label)
      assert.are.same(scope.project_id(dir) .. "-detached-" .. sha, res.key)
      assert.are.same(res.key, res.identity)
      assert.are.same(sha, res.commit_oid)
      assert.are_not.same(scope.for_commit(dir, "HEAD").key, res.key)
    end)

    it("returns nil, 'not a git repository' for a non-git directory", function()
      local dir = temp_dir()
      local res, err = scope.resolve(dir)
      assert.is_nil(res)
      assert.are.same("not a git repository", err)
    end)
  end)

  describe("revision scopes", function()
    it("resolve_ref pins a ref to its short commit id", function()
      local dir = temp_dir()
      init_repo(dir)
      local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
      local sha, err = scope.resolve_ref(dir, "HEAD")
      assert.is_nil(err)
      assert.are.same(short, sha)
    end)

    it("resolve_ref errors on an invalid ref", function()
      local dir = temp_dir()
      init_repo(dir)
      local sha, err = scope.resolve_ref(dir, "does-not-exist")
      assert.is_nil(sha)
      assert.matches("invalid revision", err)
    end)

    it("git_root resolves the repo root from a subdirectory", function()
      local dir = temp_dir()
      init_repo(dir)
      local sub = dir .. "/sub"
      vim.fn.mkdir(sub, "p")
      local root, err = scope.git_root(sub)
      assert.is_nil(err)
      assert.are.same(vim.uv.fs_realpath(dir), vim.uv.fs_realpath(root))
    end)

    it("for_commit keys on the full resolved object id and displays its short id", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local oid = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
      local res, err = scope.for_commit(dir, "HEAD")
      assert.is_nil(err)
      assert.are.same(scope.project_id(dir) .. "-commit-" .. oid, res.key)
      assert.are.same(oid, res.commit_oid)
      assert.are.same(short, res.commit_sha)
      assert.are.same(short, res.short_sha)
      assert.is_true(res.pinned)
    end)

    it("for_range pins both full object ids and displays the resolved tip", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local base = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      git(dir, "-c", "commit.gpgsign=false", "-c", "user.email=t@t", "-c", "user.name=t",
        "commit", "-q", "--allow-empty", "-m", "second")
      local tip = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      local tip_short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
      local res, err = scope.for_range(dir, base, tip)
      assert.is_nil(err)
      assert.are.same(scope.project_id(dir) .. "-range-" .. base .. "-" .. tip, res.key)
      assert.are.same(tip, res.commit_oid)
      assert.are.same(tip_short, res.commit_sha)
      assert.are.same(tip_short, res.short_sha)
      assert.is_true(res.pinned)
    end)

    it("for_merge_base pins both full object ids and displays the resolved tip", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local base = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      git(dir, "-c", "commit.gpgsign=false", "-c", "user.email=t@t", "-c", "user.name=t",
        "commit", "-q", "--allow-empty", "-m", "second")
      local tip = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      local tip_short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
      local res, err = scope.for_merge_base(dir, base, tip)
      assert.is_nil(err)
      assert.are.same(scope.project_id(dir) .. "-mergebase-" .. base .. "-" .. tip, res.key)
      assert.are.same(tip, res.commit_oid)
      assert.are.same(tip_short, res.commit_sha)
      assert.are.same(tip_short, res.short_sha)
      assert.is_true(res.pinned)
    end)
  end)
end)
