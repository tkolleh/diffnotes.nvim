--- diffnotes.browser — scope-keyed notes list and compose scratch buffers.
---
--- The pure transition is the browser's actual event dispatch core. Neovim
--- buffers, windows, namespaces, autocmds, and load callbacks live in a private
--- adapter; they never enter the pure state. Stage 3 intentionally implements
--- only presentation, open/load/reload, detail state, help, confirmed reset,
--- and disposal. Compose drafts, jumps, docks, and follow are later events.

local config_mod = require("diffnotes.config")
local keyhelp = require("diffnotes.util.keyhelp")
local ordering = require("diffnotes.ordering")
local store = require("diffnotes.store")

local M = {}

local function copy(value)
  return vim.deepcopy(value)
end

local function scope_key(scope)
  if type(scope) == "string" then
    return scope
  end
  return scope and (scope.identity or scope.key) or nil
end

local function scope_short_sha(scope)
  return scope and (scope.short_sha or scope.commit_sha) or nil
end

local function validate_scope(scope)
  if type(scope) ~= "table" or not scope_key(scope) or scope_key(scope) == "" then
    return "browser open requires a scope with a non-empty identity"
  end
  if not scope_short_sha(scope) or scope_short_sha(scope) == "" then
    return "browser scope requires short_sha metadata"
  end
  return nil
end

local function success(state, effects)
  state.is_docked = #(state.docks or {}) > 0
  return { state = state, effects = effects or {} }
end

local function failure(message)
  return nil, "diffnotes.browser: " .. message
end

local function effect(kind, state, extra)
  local value = {
    kind = kind,
    scope = scope_key(state.scope),
    generation = state.generation,
  }
  for key, item in pairs(extra or {}) do
    value[key] = item
  end
  return value
end

local function copy_state(state)
  local next_state = copy(state)
  next_state.ordered_notes = copy(next_state.ordered_notes or {})
  next_state.docks = copy(next_state.docks or {})
  next_state.is_docked = #next_state.docks > 0
  return next_state
end

local function require_open(state)
  if state.lifecycle ~= "open" then
    return "browser is closed"
  end
  return nil
end

local function check_generation(state, event)
  if event.generation ~= nil and event.generation ~= state.generation then
    return ("stale browser generation %s (current %s)"):format(
      tostring(event.generation), tostring(state.generation))
  end
  return nil
end

--- Return a recency-ordered deep value copy through the shared ordering module.
---@param notes table[]
---@return table[]
function M.order_notes(notes)
  return ordering.order_notes(copy(notes or {}))
end

local function project_notes(scope, notes)
  local key = scope_key(scope)
  local projected = {}
  for index, note in ipairs(notes or {}) do
    if type(note) ~= "table" then
      return nil, "note " .. tostring(index) .. " is not a table"
    end
    local owned = copy(note)
    if owned.scope == nil then
      owned.scope = key
    end
    if owned.scope ~= key then
      return nil, ("note %s belongs to scope %s, not %s"):format(
        tostring(owned.id or index), tostring(owned.scope), tostring(key))
    end
    owned.short_sha = owned.short_sha or scope_short_sha(scope)
    projected[index] = owned
  end
  return M.order_notes(projected)
end

local function one_line(text)
  local value = tostring(text or "")
  value = value:gsub("\r\n", " "):gsub("[\r\n%z]", " ")
  return value
end

local function target_label(target)
  target = target or {}
  if target.kind == "line" then
    return tostring(target.line)
  elseif target.kind == "range" then
    return tostring(target.first) .. "-" .. tostring(target.last)
  end
  return "-"
end

local function note_short_sha(note)
  if note.short_sha ~= nil then
    return tostring(note.short_sha)
  end
  if type(note.scope) == "table" then
    local sha = scope_short_sha(note.scope)
    if sha ~= nil then
      return tostring(sha)
    end
  end
  return "?"
end

--- Display-width-aware dotted truncation of a complete row. Unlike the engine
--- helper's tiny-width edge case, widths 1 and 2 never return an overwide "...";
local function truncate_dotted(text, width)
  width = math.max(0, math.floor(tonumber(width) or 0))
  if width == 0 then
    return ""
  end
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  if width < 3 then
    return string.rep(".", width)
  end

  local marker = "..."
  local result = ""
  for index = 0, vim.fn.strchars(text) - 1 do
    local next_text = result .. vim.fn.strcharpart(text, index, 1)
    if vim.fn.strdisplaywidth(next_text .. marker) > width then
      break
    end
    result = next_text
  end
  return result .. marker
end

--- Render one file/line/range note within the supplied display-cell width.
---@param note table
---@param width number
---@return string
function M.row_text(note, width)
  note = note or {}
  local row = string.format("%s (%s): %s",
    target_label(note.target), note_short_sha(note), one_line(note.text))
  return truncate_dotted(row, width)
end

--- True exactly for resolved notes.
---@param note table
---@return boolean
function M.row_strikethrough(note)
  return note ~= nil and note.resolved == true
end

local function dispose_state(state)
  state.lifecycle = "closed"
  state.generation = state.generation + 1
  state.home_visible = false
  state.detail_visible = false
  state.list_has_focus = false
  state.follow_suppressed = false
  state.pending_follow = nil
  state.follow_due_at = nil
  state.draft = nil
  state.docks = {}
  state.is_docked = false
  return success(state, { effect("disposed", state) })
end

--- Pure Stage 3 browser transition. Inputs are never mutated and no clock,
--- storage, Neovim buffer, timer, or global runtime state is consulted.
---@param state table|nil
---@param event table
---@return table|nil result ({ state, effects })
---@return string|nil error
function M.transition(state, event)
  if type(event) ~= "table" or type(event.kind) ~= "string" then
    return failure("event requires a kind")
  end

  if state == nil then
    if event.kind ~= "open" then
      return failure("event " .. event.kind .. " requires an existing browser")
    end
    local scope_err = validate_scope(event.scope)
    if scope_err then
      return failure(scope_err)
    end
    local ordered, projection_err = project_notes(event.scope, event.notes or {})
    if not ordered then
      return failure(projection_err)
    end
    local next_state = {
      scope = copy(event.scope),
      lifecycle = "open",
      generation = 1,
      ordered_notes = ordered,
      home_visible = true,
      detail_visible = false,
      list_has_focus = true,
      follow_suppressed = false,
      pending_follow = nil,
      follow_due_at = nil,
      draft = nil,
      docks = {},
      is_docked = false,
    }
    return success(next_state, { effect("load", next_state) })
  end

  local next_state = copy_state(state)
  local generation_err = check_generation(next_state, event)
  if generation_err then
    return failure(generation_err)
  end

  if event.kind == "open" then
    local scope_err = validate_scope(event.scope)
    if scope_err then
      return failure(scope_err)
    end
    if scope_key(next_state.scope) ~= scope_key(event.scope) then
      return failure("cannot reopen a different scope in the same browser")
    end
    if next_state.lifecycle == "open" then
      return success(next_state, { effect("focus", next_state) })
    end

    local ordered, projection_err = project_notes(event.scope, event.notes or {})
    if not ordered then
      return failure(projection_err)
    end
    next_state.scope = copy(event.scope)
    next_state.lifecycle = "open"
    next_state.generation = next_state.generation + 1
    next_state.ordered_notes = ordered
    next_state.home_visible = true
    next_state.detail_visible = false
    next_state.list_has_focus = true
    next_state.follow_suppressed = false
    next_state.pending_follow = nil
    next_state.follow_due_at = nil
    next_state.draft = nil
    next_state.docks = {}
    next_state.is_docked = false
    return success(next_state, { effect("load", next_state) })
  end

  local open_err = require_open(next_state)
  if open_err then
    return failure(open_err)
  end

  if event.kind == "loaded" or event.kind == "notes_changed" then
    local ordered, projection_err = project_notes(next_state.scope, event.notes or {})
    if not ordered then
      return failure(projection_err)
    end
    next_state.ordered_notes = ordered
    return success(next_state, { effect("render", next_state) })
  elseif event.kind == "reload" then
    return success(next_state, { effect("load", next_state) })
  elseif event.kind == "toggle_detail" then
    next_state.detail_visible = not next_state.detail_visible
    return success(next_state, {})
  elseif event.kind == "help" then
    return success(next_state, { effect("help", next_state, { buffer = event.buffer }) })
  elseif event.kind == "close" or event.kind == "dispose" or event.kind == "wipeout" then
    return dispose_state(next_state)
  elseif event.kind == "clear_confirmed" then
    next_state.ordered_notes = {}
    next_state.pending_follow = nil
    next_state.follow_due_at = nil
    return success(next_state, {
      effect("scope_reset", next_state),
      effect("notes_changed", next_state, { notes = {} }),
    })
  end

  return failure("unsupported browser event: " .. event.kind)
end

-- Neovim runtime -------------------------------------------------------------

local runtimes = {} -- canonical scope key -> runtime UI adapter

local function default_load(key, callback)
  local notes, err = store.load(key)
  callback(notes, err)
end

local function default_notify(message, level)
  vim.notify("diffnotes: " .. tostring(message), level or vim.log.levels.ERROR)
end

local function make_deps(opts, previous)
  previous = previous or {}
  return {
    load = opts.load or previous.load or default_load,
    clear_scope = opts.clear_scope or previous.clear_scope or store.clear_scope,
    notify = opts.notify or previous.notify or default_notify,
  }
end

local function make_config(opts)
  local configured = config_mod.get().browser or {}
  local override = opts.config or {}
  if override.browser then
    override = override.browser
  end
  return vim.tbl_deep_extend("force",
    vim.deepcopy(config_mod.defaults.browser or {}), configured, override)
end

local function report(runtime, err)
  if err then
    runtime.deps.notify(tostring(err), vim.log.levels.ERROR)
  end
end

local function snapshot(runtime)
  if not runtime then
    return nil
  end
  return {
    scope = copy(runtime.state.scope),
    state = copy(runtime.state),
    context = copy(runtime.context),
    list_buf = runtime.list_buf,
    compose_buf = runtime.compose_buf,
    list_win = runtime.list_win,
    compose_win = runtime.compose_win,
    ns = runtime.ns,
    load_seq = runtime.load_seq,
    disposed = runtime.disposed == true,
  }
end

--- Return a value snapshot of a scope's runtime, without dependencies or live
--- mutable note/state tables. Buffer and window handles are scalar identities.
---@param scope table|string
---@return table|nil
function M.snapshot(scope)
  return snapshot(runtimes[scope_key(scope)])
end

local function valid_buf(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

local function valid_win(win)
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

local function close_window(win)
  if not valid_win(win) then
    return
  end
  local ok = pcall(vim.api.nvim_win_close, win, true)
  if not ok then
    -- Neovim cannot close the last window. Displace the browser buffer instead.
    local scratch = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_win_set_buf, win, scratch)
  end
end

local function cleanup_runtime(runtime)
  if runtime.disposed then
    return
  end
  runtime.disposed = true
  runtime.load_seq = runtime.load_seq + 1
  keyhelp.close_for(runtime.list_buf)
  keyhelp.close_for(runtime.compose_buf)

  if runtime.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, runtime.augroup)
    runtime.augroup = nil
  end
  close_window(runtime.compose_win)
  close_window(runtime.list_win)
  if valid_buf(runtime.compose_buf) then
    pcall(vim.api.nvim_buf_delete, runtime.compose_buf, { force = true })
  end
  if valid_buf(runtime.list_buf) and not runtime.wiping_list then
    pcall(vim.api.nvim_buf_delete, runtime.list_buf, { force = true })
  end
  runtime.list_buf = nil
  runtime.compose_buf = nil
  runtime.list_win = nil
  runtime.compose_win = nil
end

local function list_width(runtime)
  if valid_win(runtime.list_win) then
    return math.max(0, vim.api.nvim_win_get_width(runtime.list_win))
  end
  return runtime.rendered_width or 80
end

local function build_list(state, width)
  local lines = { "DiffNotes (" .. #state.ordered_notes .. ")" }
  local marks = {
    { row = 0, col = 0, end_col = #lines[1], hl_group = "Title" },
  }
  for index, note in ipairs(state.ordered_notes) do
    local text = M.row_text(note, width)
    lines[#lines + 1] = text
    if M.row_strikethrough(note) then
      marks[#marks + 1] = {
        row = index,
        col = 0,
        end_col = #text,
        hl_group = "DiffNotesResolved",
        priority = 200,
      }
    end
  end
  if #state.ordered_notes == 0 then
    lines[#lines + 1] = "No notes"
    marks[#marks + 1] = { row = 1, col = 0, end_col = #lines[2], hl_group = "Comment" }
  end
  return lines, marks
end

local function set_list_content(runtime, state, width)
  local buf = runtime.list_buf
  if not valid_buf(buf) then
    return nil, "browser list buffer is invalid"
  end
  local lines, marks = build_list(state, width)
  local was_modifiable = vim.api.nvim_get_option_value("modifiable", { buf = buf })
  local ok, err = pcall(function()
    vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_clear_namespace(buf, runtime.ns, 0, -1)
    for _, mark in ipairs(marks) do
      vim.api.nvim_buf_set_extmark(buf, runtime.ns, mark.row, mark.col, {
        end_col = mark.end_col,
        hl_group = mark.hl_group,
        priority = mark.priority,
      })
    end
    keyhelp.place_hint(buf, runtime.ns, 0,
      keyhelp.hint(runtime.config.keys and runtime.config.keys.help))
  end)
  local restored, restore_err = pcall(vim.api.nvim_set_option_value,
    "modifiable", was_modifiable, { buf = buf })
  if not ok then
    return nil, tostring(err)
  end
  if not restored then
    return nil, tostring(restore_err)
  end
  return true
end

local function render_list(runtime, state)
  local width = list_width(runtime)
  local ok, err = set_list_content(runtime, state, width)
  if not ok then
    return nil, err
  end
  runtime.rendered_width = width
  return true
end

local function focus_runtime(runtime)
  if valid_win(runtime.list_win) and vim.api.nvim_win_get_buf(runtime.list_win) == runtime.list_buf then
    return pcall(vim.api.nvim_set_current_win, runtime.list_win)
  end
  local wins = valid_buf(runtime.list_buf) and vim.fn.win_findbuf(runtime.list_buf) or {}
  if #wins > 0 then
    runtime.list_win = wins[1]
    return pcall(vim.api.nvim_set_current_win, wins[1])
  end
  return nil, "browser list window is not open"
end

local dispatch_runtime

local function execute_load(runtime)
  runtime.load_seq = runtime.load_seq + 1
  local seq = runtime.load_seq
  local generation = runtime.state.generation

  local ok, err = pcall(runtime.deps.load, runtime.key, function(notes, load_err)
    if runtimes[runtime.key] ~= runtime
        or runtime.state.lifecycle ~= "open"
        or runtime.state.generation ~= generation
        or runtime.load_seq ~= seq then
      return
    end
    if not notes then
      report(runtime, load_err or "failed to load notes")
      return
    end
    local _, dispatch_err = dispatch_runtime(runtime, {
      kind = "loaded",
      notes = notes,
      generation = generation,
    })
    report(runtime, dispatch_err)
  end)
  if not ok then
    report(runtime, err)
  end
  return true
end

local function has_effect(result, kind)
  for _, value in ipairs(result.effects) do
    if value.kind == kind then
      return true
    end
  end
  return false
end

local function apply_result(runtime, result)
  if has_effect(result, "disposed") then
    runtime.state = result.state
    cleanup_runtime(runtime)
    return snapshot(runtime)
  end

  local needs_render = has_effect(result, "render") or has_effect(result, "notes_changed")
  if needs_render then
    local previous = runtime.state
    local ok, render_err = render_list(runtime, result.state)
    if not ok then
      -- Best-effort rollback keeps displayed rows aligned with ordered_notes.
      pcall(render_list, runtime, previous)
      return nil, render_err
    end
  end
  runtime.state = result.state

  for _, value in ipairs(result.effects) do
    if value.kind == "load" then
      execute_load(runtime)
    elseif value.kind == "focus" then
      local ok, focus_err = focus_runtime(runtime)
      if not ok then
        return nil, tostring(focus_err)
      end
    elseif value.kind == "help" then
      local buf = value.buffer == "compose" and runtime.compose_buf or runtime.list_buf
      local title = value.buffer == "compose" and "Notes compose" or "Notes browser"
      local _, help_err = keyhelp.open(buf, {
        title = title,
        help_key = runtime.config.keys and runtime.config.keys.help,
      })
      if help_err then
        return nil, tostring(help_err)
      end
    elseif value.kind == "scope_reset" then
      -- The durable reset ran before this visible result was committed.
    elseif value.kind ~= "render" and value.kind ~= "notes_changed" then
      return nil, "unknown browser effect: " .. tostring(value.kind)
    end
  end
  return snapshot(runtime)
end

dispatch_runtime = function(runtime, event)
  local result, err = M.transition(runtime.state, event)
  if not result then
    return nil, err
  end

  if event.kind == "clear_confirmed" then
    local ok, cleared, clear_err = pcall(runtime.deps.clear_scope, runtime.key)
    if not ok then
      return nil, tostring(cleared)
    end
    if cleared == nil or cleared == false then
      return nil, tostring(clear_err or "clear failed")
    end
  end
  return apply_result(runtime, result)
end

--- Dispatch an event through the pure transition and execute its effects.
---@param scope table|string
---@param event table
---@return table|nil snapshot
---@return string|nil error
function M.dispatch(scope, event)
  local key = scope_key(scope)
  local runtime = key and runtimes[key] or nil
  if not runtime then
    return failure("no browser for scope: " .. tostring(key))
  end
  return dispatch_runtime(runtime, event)
end

--- Return the note at the current list cursor as a deep value copy. Row 1 and
--- the empty-list placeholder return nil; selection never reads storage.
---@param scope table|string
---@param win number|nil defaults to the current window
---@return table|nil note
---@return string|nil error
function M.selected_note(scope, win)
  local key = scope_key(scope)
  local runtime = key and runtimes[key] or nil
  if not runtime or runtime.state.lifecycle ~= "open" then
    return failure("no open browser for scope: " .. tostring(key))
  end
  if not win or win == 0 then
    win = vim.api.nvim_get_current_win()
  end
  if not valid_win(win) or vim.api.nvim_win_get_buf(win) ~= runtime.list_buf then
    return failure("window does not show the browser list")
  end
  local ok, cursor = pcall(vim.api.nvim_win_get_cursor, win)
  if not ok then
    return failure("cannot read browser cursor")
  end
  local note = runtime.state.ordered_notes[cursor[1] - 1]
  return note and copy(note) or nil
end

local function set_window_options(win, compose)
  local options = {
    number = false,
    relativenumber = false,
    cursorline = not compose,
    wrap = compose == true,
    linebreak = compose == true,
    signcolumn = "no",
    foldcolumn = "0",
    winfixheight = not compose,
    winfixwidth = compose == true,
  }
  for name, value in pairs(options) do
    vim.api.nvim_set_option_value(name, value, { win = win })
  end
end

local function make_buffer(name, modifiable, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, name)
  for option, value in pairs({
    buftype = "nofile",
    swapfile = false,
    bufhidden = "hide",
    modifiable = modifiable,
    filetype = filetype,
  }) do
    vim.api.nvim_set_option_value(option, value, { buf = buf })
  end
  return buf
end

local function create_home(runtime)
  local suffix = "/" .. tostring(runtime.state.generation)
  runtime.list_buf = make_buffer("diffnotes://" .. runtime.key .. suffix .. "/list", false, "diffnotes-browser")
  runtime.compose_buf = make_buffer("diffnotes://" .. runtime.key .. suffix .. "/compose", true, "diffnotes-compose")

  local height = math.max(3, math.min(runtime.height, math.floor(vim.o.lines * 0.4)))
  runtime.list_win = vim.api.nvim_open_win(runtime.list_buf, true, {
    split = "below",
    win = -1, -- full-tab width, not the width of one DiffBandit source pane
    height = height,
  })
  set_window_options(runtime.list_win, false)

  local width = math.max(20, math.min(runtime.compose_width, math.floor(vim.o.columns * 0.5)))
  runtime.compose_win = vim.api.nvim_open_win(runtime.compose_buf, false, {
    split = "right",
    win = runtime.list_win,
    width = width,
  })
  set_window_options(runtime.compose_win, true)
end

local function map_buffer(runtime, buf, lhs, rhs, section, desc)
  if not lhs or lhs == "" then
    return
  end
  vim.keymap.set("n", lhs, rhs, keyhelp.opts(buf, section, desc, {
    buffer = buf,
    nowait = true,
    noremap = true,
    silent = true,
  }))
end

local function install_mappings(runtime)
  local keys = runtime.config.keys or {}
  for _, buf in ipairs({ runtime.list_buf, runtime.compose_buf }) do
    map_buffer(runtime, buf, keys.close, function()
      M.close(runtime.key)
    end, "General", "Close the notes browser")
    map_buffer(runtime, buf, keys.help, function()
      local _, err = M.dispatch(runtime.key, {
        kind = "help",
        buffer = buf == runtime.compose_buf and "compose" or "list",
      })
      report(runtime, err)
    end, "General", "Show this key help")
  end
  map_buffer(runtime, runtime.list_buf, keys.reload, function()
    local _, err = M.dispatch(runtime.key, { kind = "reload" })
    report(runtime, err)
  end, "Browser", "Reload notes from storage")
end

local function install_autocmds(runtime)
  local generation = runtime.state.generation
  local buf = runtime.list_buf
  runtime.augroup = vim.api.nvim_create_augroup("DiffNotesBrowser" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = runtime.augroup,
    buffer = buf,
    once = true,
    callback = function()
      if runtimes[runtime.key] ~= runtime
          or runtime.list_buf ~= buf
          or runtime.state.lifecycle ~= "open"
          or runtime.state.generation ~= generation then
        return
      end
      runtime.wiping_list = true
      local _, err = dispatch_runtime(runtime, { kind = "wipeout", generation = generation })
      runtime.wiping_list = false
      report(runtime, err)
    end,
  })
  vim.api.nvim_create_autocmd("WinResized", {
    group = runtime.augroup,
    callback = function()
      if runtime.state.lifecycle ~= "open" or not valid_win(runtime.list_win) then
        return
      end
      for _, win in ipairs(vim.v.event.windows or {}) do
        if win == runtime.list_win and runtime.rendered_width ~= list_width(runtime) then
          local _, err = render_list(runtime, runtime.state)
          report(runtime, err)
          return
        end
      end
    end,
  })
end

--- Open, focus, or reopen a scope's browser. The initial projection comes from
--- store.for_scope when notes is nil; only the load effect reads durable storage.
--- opts.load(scope_key, callback) supports synchronous or deferred adapters;
--- callback receives (notes|nil, err|nil). opts.context is opaque captured diff
--- context retained for later compose/jump stages, never resolved during render.
---@param scope table canonical scope
---@param notes table[]|nil cached notes
---@param opts table|nil ({ config, context, load, clear_scope, notify, height, compose_width })
---@return table|nil snapshot
---@return string|nil error
function M.open(scope, notes, opts)
  opts = opts or {}
  local scope_err = validate_scope(scope)
  if scope_err then
    return failure(scope_err)
  end
  local key = scope_key(scope)
  local runtime = runtimes[key]
  local was_open = runtime and runtime.state.lifecycle == "open"

  if notes == nil and not was_open then
    notes = store.for_scope(key)
  end
  local result, err = M.transition(runtime and runtime.state or nil, {
    kind = "open",
    scope = scope,
    notes = notes or {},
  })
  if not result then
    return nil, err
  end

  if runtime then
    runtime.deps = make_deps(opts, runtime.deps)
    runtime.config = make_config(opts)
    if opts.context ~= nil then
      runtime.context = copy(opts.context)
    end
    runtime.height = opts.height or runtime.height
    runtime.compose_width = opts.compose_width or runtime.compose_width
  else
    runtime = {
      key = key,
      deps = make_deps(opts),
      config = make_config(opts),
      context = copy(opts.context),
      height = opts.height or 15,
      compose_width = opts.compose_width or 40,
      load_seq = 0,
      disposed = false,
      ns = vim.api.nvim_create_namespace("DiffNotesBrowser" .. key),
    }
    runtimes[key] = runtime
  end

  if was_open then
    return apply_result(runtime, result)
  end

  runtime.state = result.state
  runtime.disposed = false
  local ok, create_err = pcall(function()
    create_home(runtime)
    local rendered, render_err = render_list(runtime, result.state)
    if not rendered then
      error(render_err)
    end
    install_mappings(runtime)
    install_autocmds(runtime)
  end)
  if not ok then
    dispatch_runtime(runtime, { kind = "dispose" })
    return nil, tostring(create_err)
  end

  if #result.state.ordered_notes > 0 and valid_win(runtime.list_win) then
    pcall(vim.api.nvim_win_set_cursor, runtime.list_win, { 2, 0 })
  end
  return apply_result(runtime, result)
end

--- Externally idempotent close. Pure close-on-closed remains an error, while
--- repeated UI cleanup returns the retained closed snapshot without effects.
---@param scope table|string
---@return table|nil snapshot
function M.close(scope)
  local key = scope_key(scope)
  local runtime = key and runtimes[key] or nil
  if not runtime then
    return nil
  end
  if runtime.state.lifecycle == "closed" then
    return snapshot(runtime)
  end
  return dispatch_runtime(runtime, { kind = "close" })
end

--- Dispose every browser and clear the registry (tests; no storage deletion).
function M.reset()
  local keys = {}
  for key in pairs(runtimes) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  for _, key in ipairs(keys) do
    M.close(key)
  end
  runtimes = {}
  keyhelp.close()
end

return M
