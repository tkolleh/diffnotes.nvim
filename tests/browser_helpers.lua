local model = require("hunknotes.model")
local browser = require("hunknotes.browser")

local H = {}

function H.scope(key, branch)
  key = key or "scope-a"
  branch = branch == nil and "main" or branch
  return {
    identity = key,
    key = key,
    label = branch,
    project_root = "/repo",
    branch_name = branch,
    commit_sha = "3fe8d1w",
    short_sha = "3fe8d1w",
    commit_oid = string.rep("3", 40),
    pinned = false,
  }
end

function H.note(scope, id, created_at, target)
  local n = model.note(id, "alice", "note " .. id, target or model.target_line("a.lua", "left", 4))
  n.scope = scope.key
  n.branch_name = scope.branch_name
  n.commit_oid = scope.commit_oid
  n.commit_sha = scope.commit_sha
  n.created_at = created_at or 100
  n.modified_at = nil
  n.resolved = false
  return n
end

function H.effects(result, kind)
  local found = {}
  for _, effect in ipairs(result and result.effects or {}) do
    if effect.kind == kind then
      found[#found + 1] = effect
    end
  end
  return found
end

function H.open(scope, notes)
  local result, err = browser.transition(nil, {
    kind = "open",
    scope = scope,
    notes = notes or {},
  })
  assert.is_nil(err)
  assert.is_not_nil(result)
  return result.state, result
end

function H.reject(state, event)
  local result, err = browser.transition(state, event)
  assert.is_nil(result)
  assert.is_not_nil(err)
  assert.is_true(err ~= "")
end

function H.no_effect(result)
  assert.is_not_nil(result)
  assert.are.same({}, result.effects)
end

return H
