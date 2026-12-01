--- diffnotes.scope — storage scope identity for a worktree diff.
---
--- Resolves a stable, filename-safe scope key from a git root. This is the
--- only module that shells out to git for this purpose; it holds no diffnotes
--- state. The key is `project_id .. "-" .. encode(branch)`, so notes for the
--- same repository and branch land in the same scope while distinct branches
--- (and distinct repositories) stay separate.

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

--- Resolve the storage scope for the current branch/revision of a git root.
---@param git_root string absolute path to a git repository
---@return table|nil scope { key = string, label = string }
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

  if branch == "HEAD" then
    out = vim.fn.system({ "git", "-C", git_root, "rev-parse", "--short", "HEAD" })
    if vim.v.shell_error ~= 0 then
      return nil, "not a git repository"
    end
    branch = trim_newline(out)
    if branch == "" then
      return nil, "not a git repository"
    end
  end

  return { key = M.project_id(git_root) .. "-" .. M.encode(branch), label = branch }
end

return M
