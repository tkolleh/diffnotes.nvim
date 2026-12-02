local diff

describe("diffnotes.diff", function()
  local saved
  local fake

  before_each(function()
    saved = package.loaded["diffbandit"]

    fake = {
      snapshot = nil,
      get_session_args = nil,
      git_args = nil,
      git_result = nil,
      git_err = nil,
      goto_file_args = nil,
      goto_file_result = false,
    }

    fake.get_session = function(tabpage)
      fake.get_session_args = tabpage
      return fake.snapshot
    end

    fake.git = function(opts)
      fake.git_args = opts
      return fake.git_result, fake.git_err
    end

    fake.goto_file = function(tabpage, path)
      fake.goto_file_args = { tabpage = tabpage, path = path }
      return fake.goto_file_result
    end

    fake.git_commit_args = nil
    fake.git_commit_result = nil
    fake.git_commit_err = nil
    fake.git_commit = function(rev)
      fake.git_commit_args = rev
      return fake.git_commit_result, fake.git_commit_err
    end

    fake.git_compare_args = nil
    fake.git_compare_result = nil
    fake.git_compare_err = nil
    fake.git_compare = function(base, tip, opts)
      fake.git_compare_args = { base = base, tip = tip, opts = opts }
      return fake.git_compare_result, fake.git_compare_err
    end

    package.loaded["diffbandit"] = fake
    diff = require("diffnotes.diff")
  end)

  after_each(function()
    package.loaded["diffbandit"] = saved
  end)

  describe("available", function()
    it("is true when the engine is stubbed", function()
      assert.is_true(diff.available())
    end)
  end)

  describe("get_session", function()
    it("passes the snapshot through", function()
      local snap = { id = "s1", tabpage = 1 }
      fake.snapshot = snap
      assert.are.same(snap, diff.get_session(vim.api.nvim_get_current_tabpage()))
    end)

    it("passes the tabpage through to the engine", function()
      local tab = vim.api.nvim_get_current_tabpage()
      diff.get_session(tab)
      assert.are.same(tab, fake.get_session_args)
    end)

    it("returns nil when the fake returns nil", function()
      fake.snapshot = nil
      assert.is_nil(diff.get_session(vim.api.nvim_get_current_tabpage()))
    end)
  end)

  describe("get_buffers", function()
    it("maps left_buf and right_buf", function()
      fake.snapshot = { left_buf = 3, right_buf = 7 }
      local left, right = diff.get_buffers(vim.api.nvim_get_current_tabpage())
      assert.are.same(3, left)
      assert.are.same(7, right)
    end)

    it("returns nil, nil when there is no session", function()
      fake.snapshot = nil
      local left, right = diff.get_buffers(vim.api.nvim_get_current_tabpage())
      assert.is_nil(left)
      assert.is_nil(right)
    end)
  end)

  describe("get_paths", function()
    it("prefers left_relpath and right_relpath", function()
      fake.snapshot = {
        left_relpath = "lua/foo.lua",
        right_relpath = "lua/bar.lua",
        left_path = "/repo/lua/foo.lua",
        right_path = "/repo/lua/bar.lua",
        git_root = "/repo",
      }
      local left, right = diff.get_paths(vim.api.nvim_get_current_tabpage())
      assert.are.same("lua/foo.lua", left)
      assert.are.same("lua/bar.lua", right)
    end)

    it("relativizes left_path/right_path against git_root", function()
      fake.snapshot = {
        left_relpath = nil,
        right_relpath = nil,
        left_path = "/repo/src/a.lua",
        right_path = "/repo/src/b.lua",
        git_root = "/repo",
      }
      local left, right = diff.get_paths(vim.api.nvim_get_current_tabpage())
      assert.are.same("src/a.lua", left)
      assert.are.same("src/b.lua", right)
    end)

    it("falls back to fnamemodify(':.' ) when git_root is absent", function()
      fake.snapshot = {
        left_relpath = nil,
        right_relpath = nil,
        left_path = "/some/where/a.lua",
        right_path = "/some/where/b.lua",
        git_root = nil,
      }
      local left, right = diff.get_paths(vim.api.nvim_get_current_tabpage())
      assert.are.same(vim.fn.fnamemodify("/some/where/a.lua", ":."), left)
      assert.are.same(vim.fn.fnamemodify("/some/where/b.lua", ":."), right)
    end)

    it("returns nil for a side with no path", function()
      fake.snapshot = {
        left_relpath = nil,
        right_relpath = "b.lua",
        left_path = nil,
        right_path = nil,
        git_root = "/repo",
      }
      local left, right = diff.get_paths(vim.api.nvim_get_current_tabpage())
      assert.is_nil(left)
      assert.are.same("b.lua", right)
    end)
  end)

  describe("get_git_root", function()
    it("returns the session git_root", function()
      fake.snapshot = { git_root = "/repo" }
      assert.are.same("/repo", diff.get_git_root(vim.api.nvim_get_current_tabpage()))
    end)

    it("returns nil when there is no session", function()
      fake.snapshot = nil
      assert.is_nil(diff.get_git_root(vim.api.nvim_get_current_tabpage()))
    end)
  end)

  describe("side_for_buffer", function()
    it("returns 'left' for the left buffer", function()
      fake.snapshot = { left_buf = 3, right_buf = 7 }
      assert.are.same("left", diff.side_for_buffer(vim.api.nvim_get_current_tabpage(), 3))
    end)

    it("returns 'right' for the right buffer", function()
      fake.snapshot = { left_buf = 3, right_buf = 7 }
      assert.are.same("right", diff.side_for_buffer(vim.api.nvim_get_current_tabpage(), 7))
    end)

    it("returns nil for an unknown/panel buffer", function()
      fake.snapshot = { left_buf = 3, right_buf = 7 }
      assert.is_nil(diff.side_for_buffer(vim.api.nvim_get_current_tabpage(), 99))
    end)
  end)

  describe("open_worktree", function()
    it("calls git({}) and propagates the session", function()
      local sess = { id = "s1" }
      fake.git_result = sess
      fake.git_err = nil
      local got, err = diff.open_worktree()
      assert.are.same(sess, got)
      assert.is_nil(err)
      assert.are.same({}, fake.git_args)
    end)

    it("propagates a nil session and error", function()
      fake.git_result = nil
      fake.git_err = "not a git repository"
      local got, err = diff.open_worktree()
      assert.is_nil(got)
      assert.are.same("not a git repository", err)
      assert.are.same({}, fake.git_args)
    end)
  end)

  describe("jump_to_file", function()
    it("delegates to goto_file", function()
      local tab = vim.api.nvim_get_current_tabpage()
      fake.goto_file_result = true
      assert.is_true(diff.jump_to_file(tab, "lua/foo.lua"))
      assert.are.same({ tabpage = tab, path = "lua/foo.lua" }, fake.goto_file_args)
    end)

    it("returns false when goto_file returns false", function()
      fake.goto_file_result = false
      assert.is_false(diff.jump_to_file(vim.api.nvim_get_current_tabpage(), "nope.lua"))
    end)
  end)

  describe("EVENTS", function()
    it("returns the engine event names", function()
      assert.are.same({
        open = "DiffBanditSessionOpen",
        close = "DiffBanditSessionClose",
        file_changed = "DiffBanditFileChanged",
        queue_changed = "DiffBanditQueueChanged",
      }, diff.EVENTS())
    end)
  end)

  describe("revision openers", function()
    it("open_commit calls git_commit(rev)", function()
      fake.git_commit_result = { id = "s" }
      local got = diff.open_commit("abc123")
      assert.are.same(fake.git_commit_result, got)
      assert.are.same("abc123", fake.git_commit_args)
    end)

    it("open_range calls git_compare(base, tip, { direct = true })", function()
      fake.git_compare_result = { id = "s" }
      local got = diff.open_range("a", "b")
      assert.are.same(fake.git_compare_result, got)
      assert.are.same({ base = "a", tip = "b", opts = { direct = true } }, fake.git_compare_args)
    end)

    it("open_merge_base calls git_compare(base, tip) without direct", function()
      fake.git_compare_result = { id = "s" }
      local got = diff.open_merge_base("a", "b")
      assert.are.same(fake.git_compare_result, got)
      assert.are.same({ base = "a", tip = "b", opts = nil }, fake.git_compare_args)
    end)
  end)

  describe("when the engine is missing", function()
    before_each(function()
      package.loaded["diffbandit"] = nil
    end)

    it("available() is false", function()
      assert.is_false(diff.available())
    end)

    it("get_session returns nil", function()
      assert.is_nil(diff.get_session(vim.api.nvim_get_current_tabpage()))
    end)

    it("get_buffers returns nil, nil", function()
      local left, right = diff.get_buffers(vim.api.nvim_get_current_tabpage())
      assert.is_nil(left)
      assert.is_nil(right)
    end)

    it("get_paths returns nil, nil", function()
      local left, right = diff.get_paths(vim.api.nvim_get_current_tabpage())
      assert.is_nil(left)
      assert.is_nil(right)
    end)

    it("get_git_root returns nil", function()
      assert.is_nil(diff.get_git_root(vim.api.nvim_get_current_tabpage()))
    end)

    it("side_for_buffer returns nil", function()
      assert.is_nil(diff.side_for_buffer(vim.api.nvim_get_current_tabpage(), 3))
    end)

    it("open_worktree returns nil and an error", function()
      local got, err = diff.open_worktree()
      assert.is_nil(got)
      assert.is_not_nil(err)
    end)

    it("jump_to_file returns false", function()
      assert.is_false(diff.jump_to_file(vim.api.nvim_get_current_tabpage(), "x.lua"))
    end)
  end)
end)
