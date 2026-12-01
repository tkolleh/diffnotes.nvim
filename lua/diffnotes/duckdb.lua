--- diffnotes.duckdb — short-lived DuckDB CLI subprocess helper.
---
--- This is the ONLY module that invokes the `duckdb` CLI. There is no
--- persistent connection and no FFI binding: every operation spawns one
--- short-lived subprocess via `vim.system` and waits for it with a bounded
--- timeout. Arguments are passed directly as a list, never through a shell
--- string.

local M = {}

local TIMEOUT_MS = 5000
local RETRY_SLEEP_MS = 50
local MAX_RETRIES = 3

---@type string[] lowercase substrings that signal DuckDB lock contention.
local LOCK_PATTERNS = { "conflicting lock", "could not set lock" }

--- True when `stderr` indicates DuckDB lock contention.
---@param stderr string|nil
---@return boolean
local function is_lock_contention(stderr)
  if type(stderr) ~= "string" or stderr == "" then
    return false
  end
  local lower = stderr:lower()
  for _, pattern in ipairs(LOCK_PATTERNS) do
    if lower:find(pattern, 1, true) then
      return true
    end
  end
  return false
end

--- Build a non-empty error message from a completed result.
---@param result table vim.SystemCompleted
---@return string
local function error_message(result)
  if type(result.stderr) == "string" and result.stderr ~= "" then
    return result.stderr
  end
  return "duckdb exited " .. tostring(result.code)
end

--- Run `cmd` to completion, retrying only on lock contention.
---
--- Each attempt waits up to TIMEOUT_MS. A timeout is reported by the process
--- being killed with exit code 124; a spawn failure throws inside vim.system
--- and is caught here. Non-zero exits return nil plus an error, preferring
--- stderr. On lock contention the call is retried (up to MAX_RETRIES retries,
--- sleeping RETRY_SLEEP_MS between them); other errors are returned as-is.
---
---@param cmd string[]
---@return table? result vim.SystemCompleted on success
---@return string? err
local function run(cmd)
  local retries = 0
  while true do
    local ok, obj = pcall(vim.system, cmd, { text = true })
    if not ok or type(obj) ~= "table" then
      return nil, "failed to start duckdb: " .. tostring(obj)
    end

    local result = obj:wait(TIMEOUT_MS)
    if result.code == 124 then
      return nil, "duckdb timed out after " .. TIMEOUT_MS .. " ms"
    elseif result.code == 0 then
      return result
    elseif is_lock_contention(result.stderr) and retries < MAX_RETRIES then
      retries = retries + 1
      vim.wait(RETRY_SLEEP_MS)
    else
      return nil, error_message(result)
    end
  end
end

--- Run a query and return the decoded JSON rows (a list of row tables).
---@param db_path string
---@param sql string
---@return table? rows
---@return string? err
function M.query(db_path, sql)
  local result, err = run({ "duckdb", db_path, "-json", "-c", sql })
  if result == nil then
    return nil, err
  end

  local ok, decoded = pcall(vim.json.decode, result.stdout)
  if not ok then
    return nil, "failed to parse duckdb output: " .. tostring(decoded)
  end
  return decoded
end

--- Run a statement (no result rows). Returns true on success, nil plus an
--- error on failure.
---@param db_path string
---@param sql string
---@return boolean? ok
---@return string? err
function M.exec(db_path, sql)
  local result, err = run({ "duckdb", db_path, "-c", sql })
  if result == nil then
    return nil, err
  end
  return true
end

return M
