--- diffnotes.scope — storage scope identity for a worktree or revision diff.
---
--- Resolves a stable, filename-safe scope key from a git root. This is the
--- only module that shells out to git for this purpose; it holds no diffnotes
--- state. Canonical keys use full Git object ids; short ids are captured only
--- for display. Worktree keys include project, branch, and resolved HEAD, while
--- revision keys include every resolved endpoint and the comparison mode.

local M = {}

--- Collision-safe, reversible, filename-safe encoding of a scope string.
--- Percent-encodes every byte NOT in [A-Za-z0-9._-] as %XX (uppercase hex), so
--- two scope strings that differ only in punctuation can never collide.
---@param scope string
---@return string encoded
function M.encode(scope)
  return (string.gsub(scope, "[^A-Za-z0-9._-]", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

--- A short, filename-safe, stable hash of the absolute git_root path.
---@param git_root string absolute path
---@return string first 12 hex chars of sha256(git_root)
function M.project_id(git_root)
  return string.sub(vim.fn.sha256(git_root), 1, 12)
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

--- Construct the complete value passed through session, store, and browser.
---@param git_root string
---@param key string canonical storage identity
---@param label string|nil
---@param branch_name string|nil
---@param ids table ({ oid = string, sha = string })
---@param pinned boolean
---@return table scope
local function make_scope(git_root, key, label, branch_name, ids, pinned)
  return {
    identity = key,
    key = key,
    label = label,
    project_root = git_root,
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

  local project = M.project_id(git_root)
  if branch == "HEAD" then
    local key = project .. "-detached-" .. ids.oid
    return make_scope(git_root, key, ids.sha, nil, ids, true)
  end

  local key = project .. "-worktree-" .. M.encode(branch) .. "-" .. ids.oid
  return make_scope(git_root, key, branch, branch, ids, false)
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
  local key = M.project_id(git_root) .. "-commit-" .. ids.oid
  return make_scope(git_root, key, rev, nil, ids, true)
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
  local key = M.project_id(git_root) .. "-range-" .. base_ids.oid .. "-" .. tip_ids.oid
  return make_scope(git_root, key, base .. ".." .. tip, nil, tip_ids, true)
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
  local key = M.project_id(git_root) .. "-mergebase-" .. base_ids.oid .. "-" .. tip_ids.oid
  return make_scope(git_root, key, base .. "..." .. tip, nil, tip_ids, true)
end

return M
