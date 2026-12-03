--- diffnotes.commands — user command handlers.
---
--- Commands and keymaps call the same actions (diffnotes.notes); this module
--- only owns the prompt-and-report UX around them.

local diff = require("diffnotes.diff")
local duckdb = require("diffnotes.duckdb")
local notes = require("diffnotes.notes")
local session = require("diffnotes.session")
local store = require("diffnotes.store")
local scope_mod = require("diffnotes.scope")

local M = {}

local function current_tab()
  return vim.api.nvim_get_current_tabpage()
end

--- Open a working-tree diff via the engine.
function M.open()
  if not diff.available() then
    vim.notify("diffnotes: DiffBandit is not installed", vim.log.levels.ERROR)
    return
  end
  local _, err = diff.open_worktree()
  if err then
    vim.notify("diffnotes: " .. tostring(err), vim.log.levels.ERROR)
  end
end

--- Report DuckDB executable/query health without opening a scope database.
function M.diagnostics()
  local report, err = duckdb.diagnostics()
  if not report then
    vim.notify("diffnotes: " .. (err or "DuckDB diagnostics failed"), vim.log.levels.ERROR)
    return
  end
  vim.notify("diffnotes: " .. report.version .. "; health query OK", vim.log.levels.INFO)
end

local function prompt_add(opts)
  vim.ui.input({ prompt = "Note: " }, function(text)
    if text == nil or text == "" then
      return -- cancelled or empty: no note
    end
    local note, err = notes.add(current_tab(), text, opts)
    if not note then
      vim.notify("diffnotes: " .. (err or "could not add note"), vim.log.levels.ERROR)
    end
  end)
end

--- Add a line note, or a range note when `range` is given.
---@param range table|nil ({ first, last })
function M.add(range)
  prompt_add({ range = range })
end

--- Add a file note.
function M.file()
  prompt_add({ file = true })
end

--- Clear (reset) the current scope's notes after confirmation. Default No.
function M.clear()
  local att = session.get(current_tab())
  if not att then
    vim.notify("diffnotes: no active review", vim.log.levels.ERROR)
    return
  end
  local label = att.scope_label or att.storage_scope
  local choice = vim.fn.confirm("Clear diffnotes for " .. label .. "?", "&No\n&Yes", 1)
  if choice ~= 2 then
    return
  end
  local ok, err = store.clear_scope(att.storage_scope)
  if not ok then
    vim.notify("diffnotes: " .. (err or "clear failed"), vim.log.levels.ERROR)
  end
end

--- List notes and jump to the selected one. Cancelling the picker is a no-op.
function M.list()
  local tab = current_tab()
  local list, err = notes.list(tab)
  if not list then
    vim.notify("diffnotes: " .. (err or "no notes"), vim.log.levels.ERROR)
    return
  end
  if #list == 0 then
    vim.notify("diffnotes: no notes", vim.log.levels.INFO)
    return
  end
  vim.ui.select(list, {
    prompt = "DiffNotes",
    format_item = function(note)
      local t = note.target
      local where
      if t.kind == "file" then
        where = "file " .. t.path
      elseif t.kind == "line" then
        where = t.side .. " line " .. t.line .. " " .. t.path
      else
        where = t.side .. " range " .. t.first .. "-" .. t.last .. " " .. t.path
      end
      return where .. " — " .. note.text:gsub("\n", " ")
    end,
  }, function(choice)
    if choice == nil then
      return -- cancelled
    end
    local ok, jerr = notes.jump(tab, choice)
    if not ok then
      vim.notify("diffnotes: " .. (jerr or "jump failed"), vim.log.levels.ERROR)
    end
  end)
end

--- Export the current scope's notes as Markdown to the clipboard.
function M.export()
  local markdown, err = notes.export_markdown(current_tab())
  if not markdown then
    vim.notify("diffnotes: " .. (err or "export failed"), vim.log.levels.ERROR)
    return
  end
  if vim.fn.has("clipboard") == 0 then
    vim.notify("diffnotes: clipboard not available", vim.log.levels.ERROR)
    return
  end
  vim.fn.setreg("+", markdown)
  vim.notify("diffnotes: exported to clipboard", vim.log.levels.INFO)
end

--- Close the review (the DiffBandit session) without deleting notes.
function M.close()
  local ok = diff.close()
  if not ok then
    vim.notify("diffnotes: no active review", vim.log.levels.ERROR)
  end
end

--- Shared revision-review opener: resolve the scope before opening so the
--- SessionOpen handler captures the right (revision) scope, not the branch.
---@param resolve_scope fun(root: string): table|nil, string|nil
---@param open_review fun(): table|nil, string|nil
local function open_revision(resolve_scope, open_review)
  if not diff.available() then
    vim.notify("diffnotes: DiffBandit is not installed", vim.log.levels.ERROR)
    return
  end
  local root, rerr = scope_mod.git_root(vim.fn.getcwd())
  if not root then
    vim.notify("diffnotes: " .. (rerr or "not a git repository"), vim.log.levels.ERROR)
    return
  end
  local scope, serr = resolve_scope(root)
  if not scope then
    vim.notify("diffnotes: " .. (serr or "invalid revision"), vim.log.levels.ERROR)
    return
  end
  session.set_pending_scope(scope)
  local _, err = open_review()
  if err then
    session.take_pending_scope() -- clear the staged scope if no session opened
    vim.notify("diffnotes: " .. tostring(err), vim.log.levels.ERROR)
  end
end

--- Open a single-commit review (rev vs its parent).
---@param rev string
function M.commit(rev)
  open_revision(function(root) return scope_mod.for_commit(root, rev) end,
    function() return diff.open_commit(rev) end)
end

--- Open a direct (tip-to-tip) range review.
---@param base string
---@param tip string
function M.range(base, tip)
  open_revision(function(root) return scope_mod.for_range(root, base, tip) end,
    function() return diff.open_range(base, tip) end)
end

--- Open a merge-base range review (fork-point to tip).
---@param base string
---@param tip string
function M.merge_base(base, tip)
  open_revision(function(root) return scope_mod.for_merge_base(root, base, tip) end,
    function() return diff.open_merge_base(base, tip) end)
end

return M
