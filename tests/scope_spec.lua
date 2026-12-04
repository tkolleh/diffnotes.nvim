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

    it("distinguishes 'feature/a' from 'feature_a'", function()
      assert.are_not.same(scope.encode("feature/a"), scope.encode("feature_a"))
    end)

    it("uses uppercase hex and encodes a space", function()
      assert.are.same("a%20b", scope.encode("a b"))
    end)
  end)

  describe("project_id", function()
    -- obligation: entity-fields.Project
    it("is 12 stable lowercase hex chars", function()
      local id = scope.project_id("/some/root")
      assert.are.same(12, #id)
      assert.is_not_nil(id:match("^%x+$"))
      assert.are.same(id, scope.project_id("/some/root"))
    end)
  end)

  describe("canonical_root", function()
    it("realpaths the repository root", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local root, err = scope.canonical_root(dir)
      assert.is_nil(err)
      assert.are.same(vim.uv.fs_realpath(dir), root)
    end)

    it("returns nil, 'not a git repository' for a non-git directory", function()
      local dir = temp_dir()
      local root, err = scope.canonical_root(dir)
      assert.is_nil(root)
      assert.are.same("not a git repository", err)
    end)
  end)

  describe("resolve", function()
    -- obligation: invariant.Project.ProjectIdIsNonEmpty
    it("keys a branch by the canonical project id while retaining origin metadata", function()
      local dir = temp_dir()
      init_repo(dir, "feature/a")
      local oid = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")

      local res, err = scope.resolve(dir)
      assert.is_nil(err)
      assert.is_not_nil(res)
      assert.are.same(scope.project_id(vim.uv.fs_realpath(dir)), res.key)
      assert.are.same(res.key, res.identity)
      assert.are.same(vim.uv.fs_realpath(dir), res.project_root)
      assert.are.same("feature/a", res.label)
      assert.are.same("feature/a", res.branch_name)
      assert.are.same(oid, res.commit_oid)
      assert.are.same(short, res.commit_sha)
      assert.are.same(short, res.short_sha)
      assert.is_false(res.pinned)

      local again, err2 = scope.resolve(dir)
      assert.is_nil(err2)
      assert.are.same(res.key, again.key)
    end)

    it("keeps the same project key across new commits and branches", function()
      local dir = temp_dir()
      init_repo(dir, "feature/a")
      local first = scope.resolve(dir)

      git(dir, "-c", "commit.gpgsign=false", "-c", "user.email=t@t", "-c", "user.name=t",
        "commit", "-q", "--allow-empty", "-m", "second")
      local moved = scope.resolve(dir)
      assert.are.same(first.key, moved.key)
      assert.are_not.same(first.commit_oid, moved.commit_oid)

      git(dir, "checkout", "-q", "-b", "feature/b")
      local other_branch = scope.resolve(dir)
      assert.are.same(first.key, other_branch.key)
      assert.are.same("feature/b", other_branch.branch_name)
    end)

    it("keys a detached HEAD by the project id with nil branch origin", function()
      local dir = temp_dir()
      init_repo(dir)

      local sha = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      git(dir, "checkout", "-q", "--detach", sha)

      local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")

      local res, err = scope.resolve(dir)
      assert.is_nil(err)
      assert.is_not_nil(res)
      assert.are.same(short, res.label)
      assert.are.same(scope.project_id(vim.uv.fs_realpath(dir)), res.key)
      assert.are.same(res.key, res.identity)
      assert.is_nil(res.branch_name)
      assert.are.same(sha, res.commit_oid)
      assert.is_true(res.pinned)
    end)

    it("returns nil, 'not a git repository' for a non-git directory", function()
      local dir = temp_dir()
      local res, err = scope.resolve(dir)
      assert.is_nil(res)
      assert.are.same("not a git repository", err)
    end)
  end)

  describe("project identity unification", function()
    it("canonicalizes a symlink alias to the same project id", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local alias = temp_dir() .. "/alias"
      vim.fn.system({ "ln", "-s", dir, alias })

      local direct = scope.resolve(dir)
      local via_alias, alias_err = scope.resolve(alias)
      assert.is_nil(alias_err)
      assert.are.same(direct.key, via_alias.key)
      assert.are.same(direct.project_root, via_alias.project_root)
    end)

    it("shares one project id across a main checkout and its linked worktree", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local wt = temp_dir()
      local _, werr = git(dir, "worktree", "add", "-q", wt, "-b", "wt-branch")
      assert.are.same(0, werr)

      local main_scope = scope.resolve(dir)
      local wt_scope, wt_err = scope.resolve(wt)
      assert.is_nil(wt_err)
      assert.are.same(main_scope.key, wt_scope.key)
      assert.are.same(main_scope.project_root, wt_scope.project_root)
      assert.are.same("wt-branch", wt_scope.branch_name)
    end)

    it("keeps an independent clone a distinct project", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local clone = temp_dir()
      vim.fn.system({ "git", "clone", "-q", dir, clone })

      local direct = scope.resolve(dir)
      local cloned, clone_err = scope.resolve(clone)
      assert.is_nil(clone_err)
      assert.are_not.same(direct.key, cloned.key)
      assert.are_not.same(direct.project_root, cloned.project_root)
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

    it("for_commit keys on the project id and carries the commit as origin", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local oid = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      local short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
      local res, err = scope.for_commit(dir, "HEAD")
      assert.is_nil(err)
      assert.are.same(scope.project_id(vim.uv.fs_realpath(dir)), res.key)
      assert.are.same(res.key, res.identity)
      assert.is_nil(res.branch_name)
      assert.are.same(oid, res.commit_oid)
      assert.are.same(short, res.commit_sha)
      assert.are.same(short, res.short_sha)
      assert.is_true(res.pinned)
    end)

    it("for_range keys on the project id and carries the resolved tip as origin", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local base = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      git(dir, "-c", "commit.gpgsign=false", "-c", "user.email=t@t", "-c", "user.name=t",
        "commit", "-q", "--allow-empty", "-m", "second")
      local tip = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      local tip_short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
      local res, err = scope.for_range(dir, base, tip)
      assert.is_nil(err)
      assert.are.same(scope.project_id(vim.uv.fs_realpath(dir)), res.key)
      assert.is_nil(res.branch_name)
      assert.are.same(tip, res.commit_oid)
      assert.are.same(tip_short, res.commit_sha)
      assert.are.same(tip_short, res.short_sha)
      assert.is_true(res.pinned)
    end)

    it("for_merge_base keys on the project id and carries the resolved tip as origin", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local base = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      git(dir, "-c", "commit.gpgsign=false", "-c", "user.email=t@t", "-c", "user.name=t",
        "commit", "-q", "--allow-empty", "-m", "second")
      local tip = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      local tip_short = git(dir, "rev-parse", "--short", "HEAD"):gsub("%s+$", "")
      local res, err = scope.for_merge_base(dir, base, tip)
      assert.is_nil(err)
      assert.are.same(scope.project_id(vim.uv.fs_realpath(dir)), res.key)
      assert.is_nil(res.branch_name)
      assert.are.same(tip, res.commit_oid)
      assert.are.same(tip_short, res.commit_sha)
      assert.are.same(tip_short, res.short_sha)
      assert.is_true(res.pinned)
    end)

    it("for_merge_base errors when there is no common ancestor", function()
      local dir = temp_dir()
      init_repo(dir, "main")
      local base = git(dir, "rev-parse", "HEAD"):gsub("%s+$", "")
      -- An unconnected commit object exists in the store but shares no ancestor.
      local tree = git(dir, "write-tree"):gsub("%s+$", "")
      local orphan = git(dir, "-c", "user.email=t@t", "-c", "user.name=t",
        "commit-tree", tree, "-m", "orphan"):gsub("%s+$", "")
      local res, err = scope.for_merge_base(dir, base, orphan)
      assert.is_nil(res)
      assert.matches("no common ancestor", err)
    end)
  end)
end)
