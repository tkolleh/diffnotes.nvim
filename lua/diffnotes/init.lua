--- diffnotes.nvim — file, line, and range notes for DiffBandit in Neovim.
---
--- Public entry point. Loading this module is quiet: no mappings, timers,
--- database access, or tab/window creation. `setup()` registers autocmds and is
--- idempotent (a repeated call does not duplicate them).

local M = {}

local config = require("diffnotes.config")
local diff = require("diffnotes.diff")
local hooks = require("diffnotes.hooks")

M.defaults = config.defaults

local function define_highlights()
  vim.api.nvim_set_hl(0, "DiffNotesMark", { default = true, link = "DiagnosticInfo" })
  vim.api.nvim_set_hl(0, "DiffNotesResolved", { default = true, strikethrough = true })
end

local function register_autocmds()
  local ev = diff.EVENTS()
  local augroup = vim.api.nvim_create_augroup("DiffNotes", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = augroup,
    pattern = ev.open,
    desc = "diffnotes: attach on session open",
    callback = function(args)
      hooks.on_session_open(args.data)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = augroup,
    pattern = ev.file_changed,
    desc = "diffnotes: re-render on file change",
    callback = function(args)
      hooks.on_file_changed(args.data)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = augroup,
    pattern = ev.queue_changed,
    desc = "diffnotes: re-render on file queue rebuild",
    callback = function(args)
      hooks.on_queue_changed(args.data)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = augroup,
    pattern = ev.close,
    desc = "diffnotes: detach on session close",
    callback = function(args)
      hooks.on_session_close(args.data)
    end,
  })
  vim.api.nvim_create_autocmd("TabClosed", {
    group = augroup,
    desc = "diffnotes: detach orphaned attachments",
    callback = function()
      hooks.on_tab_closed()
    end,
  })
end

--- Configure diffnotes. Idempotent: repeated calls do not duplicate autocmds.
---@param opts? table
---@return table M
function M.setup(opts)
  config.merge(opts)
  define_highlights()
  register_autocmds()
  return M
end

return M
