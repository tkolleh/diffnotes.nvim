--- hunknotes.model — note and target domain types.
---
--- Pure value transformations: no editor UI, no database access, no I/O.
--- The domain model is:
---
---   Note   = { id, author, text, target }
---   target = file(path)
---          | line(path, side, n)
---          | range(path, side, first, last)
---
--- A file target has no side or line. A line or range target must have a side
--- of "left" or "right" and positive one-based bounds. A range's bounds are
--- normalized once (first <= last); there is no "no line" sentinel value.

local M = {}

M.side = { left = "left", right = "right" }
M.kind = { file = "file", line = "line", range = "range" }

local SIDES = { [M.side.left] = true, [M.side.right] = true }

local function is_nonempty_string(v)
  return type(v) == "string" and v ~= ""
end

local function is_positive_integer(v)
  return type(v) == "number" and v >= 1 and v == math.floor(v)
end

--- Build a file target: file(path). No side or line is recorded.
---@param path string git-relative path
---@return table|nil target
---@return string|nil error
function M.target_file(path)
  if not is_nonempty_string(path) then
    return nil, "file target requires a non-empty path"
  end
  return { kind = M.kind.file, path = path }
end

--- Build a line target: line(path, side, n).
---@param path string git-relative path
---@param side "left"|"right"
---@param n number one-based line number
---@return table|nil target
---@return string|nil error
function M.target_line(path, side, n)
  if not is_nonempty_string(path) then
    return nil, "line target requires a non-empty path"
  end
  if not SIDES[side] then
    return nil, "line target requires side 'left' or 'right'"
  end
  if not is_positive_integer(n) then
    return nil, "line target requires a positive one-based line number"
  end
  return { kind = M.kind.line, path = path, side = side, line = n }
end

--- Build a range target: range(path, side, first, last). Reversed bounds are
--- normalized so first <= last.
---@param path string git-relative path
---@param side "left"|"right"
---@param first number one-based first line
---@param last number one-based last line
---@return table|nil target
---@return string|nil error
function M.target_range(path, side, first, last)
  if not is_nonempty_string(path) then
    return nil, "range target requires a non-empty path"
  end
  if not SIDES[side] then
    return nil, "range target requires side 'left' or 'right'"
  end
  if not is_positive_integer(first) or not is_positive_integer(last) then
    return nil, "range target requires positive one-based bounds"
  end
  if first > last then
    first, last = last, first
  end
  return { kind = M.kind.range, path = path, side = side, first = first, last = last }
end

--- Normalize a target into its canonical form (range bounds sorted), or nil if
--- the value is not a valid target. Never mutates the input.
---@param t table
---@return table|nil canonical target
function M.normalize_target(t)
  if type(t) ~= "table" then
    return nil
  end
  local kind = t.kind
  if kind == M.kind.file then
    if is_nonempty_string(t.path) and t.side == nil and t.line == nil then
      return { kind = kind, path = t.path }
    end
  elseif kind == M.kind.line then
    if is_nonempty_string(t.path) and SIDES[t.side] and is_positive_integer(t.line) then
      return { kind = kind, path = t.path, side = t.side, line = t.line }
    end
  elseif kind == M.kind.range then
    if is_nonempty_string(t.path) and SIDES[t.side]
      and is_positive_integer(t.first) and is_positive_integer(t.last) then
      local first, last = t.first, t.last
      if first > last then
        first, last = last, first
      end
      return { kind = kind, path = t.path, side = t.side, first = first, last = last }
    end
  end
  return nil
end

--- True if the value is a valid target.
---@param t table
---@return boolean
function M.is_target(t)
  return M.normalize_target(t) ~= nil
end

--- Structural equality of two targets, comparing normalized form. A reversed
--- range is equal to its normalized counterpart.
---@param a table
---@param b table
---@return boolean
function M.targets_equal(a, b)
  local na, nb = M.normalize_target(a), M.normalize_target(b)
  if na == nil or nb == nil then
    return false
  end
  if na.kind ~= nb.kind or na.path ~= nb.path then
    return false
  end
  if na.kind == M.kind.file then
    return true
  end
  if na.side ~= nb.side then
    return false
  end
  if na.kind == M.kind.line then
    return na.line == nb.line
  end
  return na.first == nb.first and na.last == nb.last
end

--- Build a note. Text may be multi-line.
---@param id string stable note id
---@param author string
---@param text string note body (may contain newlines)
---@param target table a valid target
---@return table|nil note
---@return string|nil error
function M.note(id, author, text, target)
  if not is_nonempty_string(id) then
    return nil, "note requires a non-empty id"
  end
  if type(author) ~= "string" then
    return nil, "note requires a string author"
  end
  if type(text) ~= "string" then
    return nil, "note requires a string text"
  end
  if not M.is_target(target) then
    return nil, "note requires a valid target"
  end
  return { id = id, author = author, text = text, target = target }
end

--- True if the value is a valid note.
---@param n table
---@return boolean
function M.is_note(n)
  return type(n) == "table"
    and is_nonempty_string(n.id)
    and type(n.author) == "string"
    and type(n.text) == "string"
    and M.is_target(n.target)
end

--- Select notes whose target equals `target`. Multiple notes may share a
--- location; no deduplication is performed.
---@param notes table[]
---@param target table
---@return table[] matching notes (new array)
function M.notes_at(notes, target)
  local out = {}
  for _, n in ipairs(notes) do
    if M.is_note(n) and M.targets_equal(n.target, target) then
      out[#out + 1] = n
    end
  end
  return out
end

return M
