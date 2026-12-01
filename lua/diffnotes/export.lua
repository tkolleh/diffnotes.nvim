--- diffnotes.export — render notes to deterministic Markdown.
---
--- Pure value transformation: no editor UI, no database access, no I/O.
--- Requires only "diffnotes.model".
---
--- Notes are grouped by target.path and rendered in a deterministic total
--- order:
---
---   1. target.path ascending (byte-wise Lua string `<`)
---   2. side rank: file = 0, left = 1, right = 2
---   3. position: line -> target.line, range -> target.first, file -> 0
---   4. id ascending (the final stable tie-breaker)

local model = require("diffnotes.model")

local M = {}

--- Rank a target's side for ordering: file = 0, left = 1, right = 2.
---@param target table
---@return number
local function side_rank(target)
  if target.kind == model.kind.file then
    return 0
  end
  if target.side == model.side.left then
    return 1
  end
  return 2 -- right
end

--- Position of a target for ordering: line -> line, range -> first, file -> 0.
---@param target table
---@return number
local function position(target)
  if target.kind == model.kind.line then
    return target.line
  end
  if target.kind == model.kind.range then
    return target.first
  end
  return 0 -- file
end

--- Human-readable label for a target's kind, side, and position.
---@param target table
---@return string
local function label_for(target)
  if target.kind == model.kind.file then
    return "file"
  end
  if target.kind == model.kind.line then
    return target.side .. " line " .. target.line
  end
  return target.side .. " range " .. target.first .. "-" .. target.last
end

--- Split text into lines on "\n", without a trailing empty line.
---@param text string
---@return string[]
local function text_lines(text)
  local lines = {}
  local start = 1
  while start <= #text do
    local s, e = text:find("\n", start, true)
    if not s then
      lines[#lines + 1] = text:sub(start)
      break
    end
    lines[#lines + 1] = text:sub(start, s - 1)
    start = e + 1
  end
  return lines
end

--- Deterministic total ordering over notes (path, side, position, id).
---@param a table
---@param b table
---@return boolean
local function note_less(a, b)
  local ta, tb = a.target, b.target
  if ta.path ~= tb.path then
    return ta.path < tb.path
  end
  local ra, rb = side_rank(ta), side_rank(tb)
  if ra ~= rb then
    return ra < rb
  end
  local pa, pb = position(ta), position(tb)
  if pa ~= pb then
    return pa < pb
  end
  return a.id < b.id
end

--- Render notes to deterministic Markdown.
---@param notes table[] list of notes
---@return string
function M.export(notes)
  local sorted = {}
  for i, n in ipairs(notes) do
    sorted[i] = n
  end
  table.sort(sorted, note_less)

  local out = { "# Diff notes" }
  local current_path = nil
  for _, n in ipairs(sorted) do
    local path = n.target.path
    if path ~= current_path then
      out[#out + 1] = ""
      out[#out + 1] = "## " .. path
      current_path = path
    end
    out[#out + 1] = "- **" .. label_for(n.target) .. "** (" .. n.author .. ")"
    if n.text ~= "" then
      for _, line in ipairs(text_lines(n.text)) do
        out[#out + 1] = "  " .. line
      end
    end
  end

  return table.concat(out, "\n") .. "\n"
end

return M
