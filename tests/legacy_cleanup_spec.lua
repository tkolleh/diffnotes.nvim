local storage = require("diffnotes.storage")
local duckdb = require("diffnotes.duckdb")

local PID = "111111111111"
local OTHER_PID = "222222222222"

local function hex40(n)
  return string.format("%040x", n)
end

local function read_bytes(path)
  local file = assert(io.open(path, "rb"))
  local bytes = file:read("*a")
  file:close()
  return bytes
end

local function write_file(path, bytes)
  local file = assert(io.open(path, "wb"))
  file:write(bytes)
  file:close()
end

local function legacy_path(name)
  return storage.base_dir() .. "/" .. name
end

describe("diffnotes.storage legacy cleanup", function()
  local original_confirm
  local original_data_dir
  local legacy_names
  local kept_sentinels -- name -> bytes, for unrelated/unknown survivors
  local review_dir

  before_each(function()
    original_confirm = vim.fn.confirm
    original_data_dir = vim.env.DIFFNOTES_DATA_DIR
    -- Every destructive fixture lives in a temporary data dir, never the
    -- developer's real DIFFNOTES_DATA_DIR.
    vim.env.DIFFNOTES_DATA_DIR = vim.fn.tempname()
    vim.fn.mkdir(storage.base_dir(), "p")

    -- Recognized legacy scoped files for this project (one of each kind plus
    -- an earlier branch-only name, sidecars, and an orphan .db.wal whose
    -- .db sibling does not exist).
    legacy_names = {
      PID .. "-worktree-feature%2Fx-" .. hex40(1) .. ".db",
      PID .. "-worktree-feature%2Fx-" .. hex40(1) .. ".db.wal",
      PID .. "-detached-" .. hex40(2) .. ".db",
      PID .. "-detached-" .. hex40(2) .. ".db.wal",
      PID .. "-commit-" .. hex40(3) .. ".db",
      -- An orphan WAL sidecar: the commit-kind .db for this oid is absent, so
      -- the .db.wal below is deleted on its own.
      PID .. "-commit-" .. hex40(4) .. ".db.wal",
      PID .. "-range-" .. hex40(5) .. "-" .. hex40(6) .. ".db",
      PID .. "-range-" .. hex40(5) .. "-" .. hex40(6) .. ".db.wal",
      PID .. "-mergebase-" .. hex40(7) .. "-" .. hex40(8) .. ".db",
      PID .. "-feature-branch.db",
      PID .. "-feature-branch.db.wal",
    }

    -- Files that must survive: another project's pid, an unknown pid-adjacent
    -- name, uppercase-hex oids (case-sensitive matching), a no-suffix file,
    -- and an unknown name.
    kept_sentinels = {
      [OTHER_PID .. "-commit-" .. hex40(9) .. ".db"] = "OTHER-PROJECT",
      [PID .. "x-commit-" .. hex40(10) .. ".db"] = "PIDX-UNKNOWN",
      [PID .. "-commit-" .. hex40(11):upper() .. ".db"] = "UPPERCASE-OID",
      [PID .. "-detached-" .. hex40(12)] = "NO-SUFFIX",
      ["random.bin"] = "UNKNOWN-NAME",
    }

    -- review.nvim-style data lives in a DIFFERENT directory and is never
    -- touched (cleanup only scans the DiffNotes data dir).
    review_dir = vim.fn.tempname()
    vim.fn.mkdir(review_dir .. "/review", "p")
    write_file(review_dir .. "/review/notes.db", "REVIEW-NVIM-DATA")

    for _, name in ipairs(legacy_names) do
      write_file(legacy_path(name), "LEGACY-" .. name)
    end
    for name, bytes in pairs(kept_sentinels) do
      write_file(legacy_path(name), bytes)
    end
    -- Reset any project DB left by a previous test so ensure_schema takes the
    -- fresh-create branch (and re-prompts).
    storage.clear(PID)
  end)

  after_each(function()
    vim.fn.confirm = original_confirm
    vim.fn.delete(review_dir, "rf")
    storage.clear(PID)
    for _, name in ipairs(legacy_names) do
      os.remove(legacy_path(name))
    end
    for name in pairs(kept_sentinels) do
      os.remove(legacy_path(name))
    end
    vim.env.DIFFNOTES_DATA_DIR = original_data_dir
  end)

  it("declined cleanup leaves every legacy file and still creates the v3 DB", function()
    vim.fn.confirm = function()
      return 1 -- No
    end

    assert.is_true(storage.ensure_schema(PID))
    for _, name in ipairs(legacy_names) do
      assert.is_not_nil(vim.uv.fs_stat(legacy_path(name)), "decline leaves " .. name)
    end
    assert.are.same("LEGACY-" .. legacy_names[1], read_bytes(legacy_path(legacy_names[1])))

    assert.are.same({}, storage.select_all(PID))
    local rows = assert(duckdb.query(storage.path_for(PID),
      "SELECT value FROM meta WHERE key = 'schema_version'", { readonly = true }))
    assert.are.same("3", rows[1].value)
  end)

  -- obligation: rule-success.CleaningUpLegacyScopedStorage
  -- obligation: rule-entity-creation.CleaningUpLegacyScopedStorage.1
  it("confirmed cleanup deletes recognized files and sidecars and imports nothing", function()
    vim.fn.confirm = function()
      return 2 -- Yes
    end

    assert.is_true(storage.ensure_schema(PID))
    for _, name in ipairs(legacy_names) do
      assert.is_nil(vim.uv.fs_stat(legacy_path(name)), "cleanup deletes " .. name)
    end

    -- The fresh project DB has ZERO rows: no legacy rows are imported.
    assert.are.same({}, storage.select_all(PID))
    local count = assert(duckdb.query(storage.path_for(PID),
      "SELECT COUNT(*) AS count FROM notes", { readonly = true }))
    assert.are.same(0, count[1].count)

    -- Unrelated files survive byte-for-byte.
    for name, bytes in pairs(kept_sentinels) do
      assert.are.same(bytes, read_bytes(legacy_path(name)), "cleanup preserves " .. name)
    end
    assert.are.same("REVIEW-NVIM-DATA", read_bytes(review_dir .. "/review/notes.db"))
  end)

  -- obligation: rule-failure.CleaningUpLegacyScopedStorage.1
  -- obligation: entity-fields.LegacyCleanupRecord
  -- obligation: invariant.OneCleanupRecordPerProject
  it("prompts only once per process for a project", function()
    local prompts = 0
    vim.fn.confirm = function()
      prompts = prompts + 1
      return 2
    end

    assert.is_true(storage.ensure_schema(PID))
    assert.is_true(storage.ensure_schema(PID))
    assert.are.same(1, prompts)
  end)

  it("reports a deletion failure, creates no v3 DB, and retry succeeds after the blocker is removed", function()
    -- A subdirectory occupies a recognized legacy position: the deletion
    -- must fail (subdirectories are never removed) without creating the DB.
    local blocker = legacy_path(PID .. "-commit-" .. hex40(13) .. ".db")
    vim.fn.mkdir(blocker, "p")

    vim.fn.confirm = function()
      return 2
    end

    local ok, err = storage.ensure_schema(PID)
    assert.is_nil(ok)
    assert.matches("is a directory", err)
    assert.is_false(storage.exists(PID))
    assert.is_not_nil(vim.uv.fs_stat(blocker))

    -- Removing the blocker lets a fresh attempt succeed (it re-prompts: the
    -- failed attempt was never memoized).
    assert.is_true(vim.uv.fs_rmdir(blocker))
    assert.is_true(storage.ensure_schema(PID))
    for _, name in ipairs(legacy_names) do
      assert.is_nil(vim.uv.fs_stat(legacy_path(name)))
    end
    assert.are.same({}, storage.select_all(PID))
  end)

  it("does not prompt when no recognized legacy files exist", function()
    local prompts = 0
    vim.fn.confirm = function()
      prompts = prompts + 1
      return 1
    end
    for _, name in ipairs(legacy_names) do
      os.remove(legacy_path(name))
    end

    assert.is_true(storage.ensure_schema(PID))
    assert.are.same(0, prompts)
    assert.are.same({}, storage.select_all(PID))
  end)
end)

describe("diffnotes.storage legacy cleanup kind-pattern edge cases", function()
  local original_confirm
  local original_data_dir

  before_each(function()
    original_confirm = vim.fn.confirm
    original_data_dir = vim.env.DIFFNOTES_DATA_DIR
    vim.env.DIFFNOTES_DATA_DIR = vim.fn.tempname()
    vim.fn.mkdir(storage.base_dir(), "p")
    storage.clear(PID)
  end)

  after_each(function()
    vim.fn.confirm = original_confirm
    storage.clear(PID)
    for _, name in ipairs(vim.fn.readdir(storage.base_dir())) do
      os.remove(storage.base_dir() .. "/" .. name)
    end
    vim.env.DIFFNOTES_DATA_DIR = original_data_dir
  end)

  local function write_sentinel(name, bytes)
    local file = assert(io.open(storage.base_dir() .. "/" .. name, "wb"))
    file:write(bytes)
    file:close()
  end

  local function exists(name)
    return vim.uv.fs_stat(storage.base_dir() .. "/" .. name) ~= nil
  end

  it("deletes an orphan .db.wal sidecar whose .db sibling does not exist", function()
    local orphan = PID .. "-commit-" .. hex40(14) .. ".db.wal"
    write_sentinel(orphan, "ORPHAN-WAL")
    vim.fn.confirm = function()
      return 2
    end

    assert.is_true(storage.ensure_schema(PID))
    assert.is_false(exists(orphan))
    assert.are.same({}, storage.select_all(PID))
  end)

  it("preserves ambiguous kind-like names that are not recognized shapes", function()
    -- A legacy branch literally named "detached-x" starts with a kind word
    -- but has no valid 40-hex tail; it is never deleted.
    local branch_like = PID .. "-detached-x.db"
    -- Trailing junk after a valid oid, and a range name with a single oid,
    -- are malformed kind shapes and must survive too.
    local trailing = PID .. "-detached-" .. hex40(15) .. "-extra.db"
    local short_range = PID .. "-range-" .. hex40(16) .. ".db"
    local recognized = PID .. "-commit-" .. hex40(17) .. ".db"
    write_sentinel(branch_like, "AMBIGUOUS-BRANCH")
    write_sentinel(trailing, "TRAILING-JUNK")
    write_sentinel(short_range, "SHORT-RANGE")
    write_sentinel(recognized, "RECOGNIZED")
    vim.fn.confirm = function()
      return 2
    end

    assert.is_true(storage.ensure_schema(PID))
    assert.is_false(exists(recognized), "recognized commit file is deleted")
    assert.is_true(exists(branch_like), "ambiguous branch-only name survives")
    assert.is_true(exists(trailing), "trailing-junk detached name survives")
    assert.is_true(exists(short_range), "single-oid range name survives")
  end)

  it("deletes a branch-only legacy name that is exactly a kind word", function()
    local bare_kind = PID .. "-worktree.db"
    write_sentinel(bare_kind, "BARE-KIND")
    vim.fn.confirm = function()
      return 2
    end

    assert.is_true(storage.ensure_schema(PID))
    assert.is_false(exists(bare_kind))
  end)

  it("does not prompt when only the project DB's own .db.wal naming pattern exists", function()
    -- <pid>.db.wal is the live project database's sidecar naming, never a
    -- legacy scoped filename; the matcher must not classify it. DuckDB
    -- reclaims the stale WAL itself during v3 creation, so the observable
    -- contract is that cleanup neither prompts for nor deletes it.
    local prompts = 0
    vim.fn.confirm = function()
      prompts = prompts + 1
      return 1
    end
    write_sentinel(PID .. ".db.wal", "PROJECT-WAL-SENTINEL")

    assert.is_true(storage.ensure_schema(PID))
    assert.are.same(0, prompts)
  end)
end)
