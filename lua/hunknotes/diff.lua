--- hunknotes.diff — thin adapter over the DiffBandit engine.
---
--- The ONLY module that requires "diffbandit". It reads curated DiffBandit
--- session snapshots and translates them into the fields hunknotes needs. It
--- holds no hunknotes state; every function is a pure translation of engine
--- data, and every getter returns nil (never raises) when the engine is absent.

local M = {}

--- Obtain the engine module: package.loaded["diffbandit"] when already loaded,
--- otherwise pcall(require, "diffbandit"). Returns the module or nil.
---@return table|nil
local function engine()
  local loaded = package.loaded["diffbandit"]
  if loaded ~= nil then
    return loaded
  end
  local ok, mod = pcall(require, "diffbandit")
  if ok and mod ~= nil then
    return mod
  end
  return nil
end

--- True iff the engine can be required.
---@return boolean
function M.available()
  return engine() ~= nil
end

--- The curated snapshot for `tabpage` (default: current tab), or nil.
---@param tabpage? number tabpage handle; nil means the current tab
---@return table|nil
function M.get_session(tabpage)
  local eng = engine()
  if not eng then
    return nil
  end
  return eng.get_session(tabpage)
end

--- The left and right buffer handles for the session in `tabpage`.
---@param tabpage? number tabpage handle; nil means the current tab
---@return number|nil left_buf
---@return number|nil right_buf
function M.get_buffers(tabpage)
  local snapshot = M.get_session(tabpage)
  if not snapshot then
    return nil, nil
  end
  return snapshot.left_buf, snapshot.right_buf
end

--- Relativize an absolute path against git_root: strip the "git_root/" prefix
--- when present, otherwise let Vim relativize against the current directory.
---@param path string|nil absolute path
---@param git_root string|nil repository root
---@return string|nil
local function relativize(path, git_root)
  if path == nil then
    return nil
  end
  if git_root ~= nil and path:sub(1, #git_root + 1) == git_root .. "/" then
    return path:sub(#git_root + 2)
  end
  return vim.fn.fnamemodify(path, ":.")
end

--- The git-relative path for one pane: prefer the snapshot's relpath, then
--- fall back to relativizing its absolute path against git_root.
---@param snapshot table
---@param relpath string|nil
---@param abs_path string|nil
---@return string|nil
local function pane_path(snapshot, relpath, abs_path)
  if relpath ~= nil then
    return relpath
  end
  return relativize(abs_path, snapshot.git_root)
end

--- Git-relative paths for the two panes.
---@param tabpage? number tabpage handle; nil means the current tab
---@return string|nil left_path
---@return string|nil right_path
function M.get_paths(tabpage)
  local snapshot = M.get_session(tabpage)
  if not snapshot then
    return nil, nil
  end
  return pane_path(snapshot, snapshot.left_relpath, snapshot.left_path),
    pane_path(snapshot, snapshot.right_relpath, snapshot.right_path)
end

--- The session's git root, or nil.
---@param tabpage? number tabpage handle; nil means the current tab
---@return string|nil
function M.get_git_root(tabpage)
  local snapshot = M.get_session(tabpage)
  if not snapshot then
    return nil
  end
  return snapshot.git_root
end

--- "left" | "right" | nil for `bufnr` within the session in `tabpage`. Gutter,
--- connector, and panel buffers return nil.
---@param tabpage number tabpage handle
---@param bufnr number buffer handle
---@return "left"|"right"|nil
function M.side_for_buffer(tabpage, bufnr)
  local snapshot = M.get_session(tabpage)
  if not snapshot then
    return nil
  end
  if bufnr == snapshot.left_buf then
    return "left"
  end
  if bufnr == snapshot.right_buf then
    return "right"
  end
  return nil
end

--- Open a working-tree diff via the engine. Propagates its return values.
---@return table|nil session
---@return string|nil err
function M.open_worktree()
  local eng = engine()
  if not eng then
    return nil, "diffbandit is not installed"
  end
  return eng.git({})
end

--- Jump the session in `tabpage` to the entry matching `path`.
---@param tabpage number tabpage handle
---@param path string git-relative path
---@return boolean
function M.jump_to_file(tabpage, path)
  local eng = engine()
  if not eng then
    return false
  end
  return eng.goto_file(tabpage, path)
end

--- Open a single-commit review (rev vs its parent). Propagates return values.
---@param rev string
---@return table|nil session
---@return string|nil err
function M.open_commit(rev)
  local eng = engine()
  if not eng then
    return nil, "diffbandit is not installed"
  end
  return eng.git_commit(rev)
end

--- Open a direct (tip-to-tip) range review.
---@param base string
---@param tip string
---@return table|nil session
---@return string|nil err
function M.open_range(base, tip)
  local eng = engine()
  if not eng then
    return nil, "diffbandit is not installed"
  end
  return eng.git_compare(base, tip, { direct = true })
end

--- Open a merge-base range review (fork-point to tip).
---@param base string
---@param tip string
---@return table|nil session
---@return string|nil err
function M.open_merge_base(base, tip)
  local eng = engine()
  if not eng then
    return nil, "diffbandit is not installed"
  end
  return eng.git_compare(base, tip)
end

--- Close the DiffBandit view in the current tab. Returns the engine's result.
---@return boolean|nil
---@return string|nil
function M.close()
  local eng = engine()
  if not eng then
    return false, "diffbandit is not installed"
  end
  return eng.close()
end

--- The DiffBandit User autocmd event names.
---@return table
function M.EVENTS()
  return {
    open = "DiffBanditSessionOpen",
    close = "DiffBanditSessionClose",
    file_changed = "DiffBanditFileChanged",
    queue_changed = "DiffBanditQueueChanged",
  }
end

return M
