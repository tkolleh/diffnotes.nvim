--- diffnotes.scope — canonical project identity and review origin metadata.
---
--- Resolves a stable, filename-safe project id from a git root and captures
--- the current review's branch/commit as informational origin metadata. This
--- is the only module that shells out to git for this purpose; it holds no
--- diffnotes state.
---
--- Identity model (docs/notes-browser-plan.md §3.2):
---   * The storage key (`identity` == `key`) is ALWAYS the project id: one
---     database per Git project, shared across branches, commits, review
---     modes, and worktrees. Branch/commit values are informational origin
---     fields only; they never enter a filename, cache key, or read predicate.
---   * Canonical project root:
---       1. `git -C <root> rev-parse --path-format=absolute --git-common-dir`
---          (older Git: plain `--git-common-dir` joined with the root),
---          realpath'd — the repository's common git dir
---          (`<main checkout>/.git` for normal layouts and linked worktrees).
---       2. The first worktree git reports from there: `git --git-dir=<common>
---          worktree list --porcelain` lists the main worktree first
---          (git-worktree(1)); realpath that. Linked worktrees of one
---          repository therefore resolve to the main checkout's root and
---          share one project id, while unrelated roots and clones never
---          merge. (The plan's `git -C <git dir> rev-parse --show-toplevel`
---          form fails on Git 2.56.1 with "must be run in a work tree" and a
---          bare `--git-dir` toplevel is cwd-dependent; the porcelain list is
---          the documented equivalent.)
---       3. Fallback: realpath(<caller toplevel>); worktrees become distinct
---          projects (flagged).
---   * `project_id` = first 12 hex chars of sha256(canonical project root).
---     Hashing the ROOT (not the .git path) keeps the hash input compatible
---     with legacy scope filenames so the one-time cleanup can recognize them.
---   * `M.encode` remains public (tested) for legacy filename recognition.

local M = {}

--- Collision-safe, reversible, filename-safe encoding of a scope string.
--- Percent-encodes every byte NOT in [A-Za-z0-9._-] as %XX (uppercase hex), so
--- two scope strings that differ only in punctuation can never collide.
--- Retained for legacy filename recognition (§3.4 of the plan).
---@param scope string
---@return string encoded
function M.encode(scope)
  return (string.gsub(scope, "[^A-Za-z0-9._-]", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

--- A short, filename-safe, stable hash of the canonical project root.
---@param project_root string absolute canonical project root path
---@return string first 12 hex chars of sha256(project_root)
function M.project_id(project_root)
  return string.sub(vim.fn.sha256(project_root), 1, 12)
end

--- Trim trailing newlines (and carriage returns) from a git command's output.
---@param s string
---@return string
local function trim_newline(s)
  return (s:gsub("[\r\n]+$", ""))
end

--- Resolve a ref once to a full commit object id, then abbreviate that object.
---@param git_root string
---@param ref string
---@return table|nil ids ({ oid = string, sha = string })
---@return string|nil error
local function resolve_ids(git_root, ref)
  local out = vim.fn.system({ "git", "-C", git_root, "rev-parse", "--verify", ref .. "^{commit}" })
  if vim.v.shell_error ~= 0 then
    return nil, "invalid revision: " .. ref
  end
  local oid = trim_newline(out)
  if oid == "" then
    return nil, "invalid revision: " .. ref
  end

  out = vim.fn.system({ "git", "-C", git_root, "rev-parse", "--short", oid })
  if vim.v.shell_error ~= 0 then
    return nil, "invalid revision: " .. ref
  end
  local sha = trim_newline(out)
  if sha == "" then
    return nil, "invalid revision: " .. ref
  end
  return { oid = oid, sha = sha }
end

--- Resolve the git root of a working directory.
---@param cwd string
---@return string|nil git root
---@return string|nil error
function M.git_root(cwd)
  local out = vim.fn.system({ "git", "-C", cwd, "rev-parse", "--show-toplevel" })
  if vim.v.shell_error ~= 0 then
    return nil, "not a git repository"
  end
  local root = trim_newline(out)
  if root == "" then
    return nil, "not a git repository"
  end
  return root
end

--- Canonical project root for a git root (see the module header).
---@param git_root string path to a git repository
---@return string|nil canonical root (realpath)
---@return string|nil error
function M.canonical_root(git_root)
  local out = vim.fn.system({ "git", "-C", git_root, "rev-parse", "--path-format=absolute", "--git-common-dir" })
  if vim.v.shell_error ~= 0 then
    out = vim.fn.system({ "git", "-C", git_root, "rev-parse", "--git-common-dir" })
    if vim.v.shell_error ~= 0 then
      return nil, "not a git repository"
    end
    local relative = trim_newline(out)
    if relative == "" then
      return nil, "not a git repository"
    end
    if relative:sub(1, 1) ~= "/" then
      out = git_root .. "/" .. relative
    end
  end
  local common = trim_newline(out)
  local common_real = common ~= "" and vim.uv.fs_realpath(common) or nil
  if not common_real then
    return nil, "not a git repository"
  end

  -- The main worktree is listed first by git-worktree(1); --git-dir keeps the
  -- caller's cwd out of work-tree discovery, unlike `-C <git dir>`.
  out = vim.fn.system({ "git", "--git-dir=" .. common_real, "worktree", "list", "--porcelain" })
  if vim.v.shell_error ~= 0 then
    -- Fallback: the caller's toplevel; worktrees become distinct projects.
    local root, err = M.git_root(git_root)
    if not root then
      return nil, err
    end
    return vim.uv.fs_realpath(root) or root
  end
  for line in out:gmatch("[^\r\n]+") do
    if line:sub(1, 9) == "worktree " then
      local root = line:sub(10)
      if root ~= "" then
        return vim.uv.fs_realpath(root) or root
      end
    end
  end
  return nil, "not a git repository"
end

--- Construct the complete value passed through session, store, and browser.
--- Branch/commit fields are informational origin metadata; the key is the
--- project id alone.
---@param project_root string canonical project root
---@param key string canonical storage identity (project id)
---@param label string|nil
---@param branch_name string|nil
---@param ids table ({ oid = string, sha = string })
---@param pinned boolean
---@return table scope
local function make_scope(project_root, key, label, branch_name, ids, pinned)
  return {
    identity = key,
    key = key,
    label = label,
    project_root = project_root,
    branch_name = branch_name,
    commit_sha = ids.sha,
    short_sha = ids.sha,
    commit_oid = ids.oid,
    pinned = pinned,
  }
end

--- Resolve the storage scope for the current branch/revision of a git root.
---@param git_root string absolute path to a git repository
---@return table|nil scope
---@return string|nil error
function M.resolve(git_root)
  local out = vim.fn.system({ "git", "-C", git_root, "rev-parse", "--abbrev-ref", "HEAD" })
  if vim.v.shell_error ~= 0 then
    return nil, "not a git repository"
  end
  local branch = trim_newline(out)
  if branch == "" then
    return nil, "not a git repository"
  end

  local ids, err = resolve_ids(git_root, "HEAD")
  if not ids then
    return nil, err
  end

  local root, cerr = M.canonical_root(git_root)
  if not root then
    return nil, cerr
  end

  if branch == "HEAD" then
    return make_scope(root, M.project_id(root), ids.sha, nil, ids, true)
  end

  return make_scope(root, M.project_id(root), branch, branch, ids, false)
end

--- Resolve a git ref to its short commit id (pinning it: a branch or HEAD is
--- frozen to the commit it names at call time).
---@param git_root string
---@param ref string
---@return string|nil short commit id
---@return string|nil error
function M.resolve_ref(git_root, ref)
  local ids, err = resolve_ids(git_root, ref)
  if not ids then
    return nil, err
  end
  return ids.sha
end

--- Scope for a single-commit review, pinned to the commit id.
---@param git_root string
---@param rev string
---@return table|nil scope
---@return string|nil error
function M.for_commit(git_root, rev)
  local ids, err = resolve_ids(git_root, rev)
  if not ids then
    return nil, err
  end
  local root, cerr = M.canonical_root(git_root)
  if not root then
    return nil, cerr
  end
  return make_scope(root, M.project_id(root), rev, nil, ids, true)
end

--- Scope for a direct (tip-to-tip) range, pinned to both endpoints.
---@param git_root string
---@param base string
---@param tip string
---@return table|nil scope
---@return string|nil error
function M.for_range(git_root, base, tip)
  local base_ids, err = resolve_ids(git_root, base)
  if not base_ids then
    return nil, err
  end
  local tip_ids, terr = resolve_ids(git_root, tip)
  if not tip_ids then
    return nil, terr
  end
  local root, cerr = M.canonical_root(git_root)
  if not root then
    return nil, cerr
  end
  return make_scope(root, M.project_id(root), base .. ".." .. tip, nil, tip_ids, true)
end

--- Scope for a merge-base review, pinned to both endpoints and the mode.
--- Verifies a common ancestor exists so the error is clear before opening.
---@param git_root string
---@param base string
---@param tip string
---@return table|nil scope
---@return string|nil error
function M.for_merge_base(git_root, base, tip)
  local base_ids, err = resolve_ids(git_root, base)
  if not base_ids then
    return nil, err
  end
  local tip_ids, terr = resolve_ids(git_root, tip)
  if not tip_ids then
    return nil, terr
  end
  vim.fn.system({ "git", "-C", git_root, "merge-base", base_ids.oid, tip_ids.oid })
  if vim.v.shell_error ~= 0 then
    return nil, "no common ancestor for " .. base .. " and " .. tip
  end
  local root, cerr = M.canonical_root(git_root)
  if not root then
    return nil, cerr
  end
  return make_scope(root, M.project_id(root), base .. "..." .. tip, nil, tip_ids, true)
end

return M
