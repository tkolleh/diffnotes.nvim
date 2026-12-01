local target = require("diffnotes.target")

describe("diffnotes.target", function()
  describe("resolve_file", function()
    it("builds a file target for the left side", function()
      local t, err = target.resolve_file({ side = "left", left_path = "lua/foo.lua", right_path = "lua/bar.lua" })
      assert.is_nil(err)
      assert.are.same({ kind = "file", path = "lua/foo.lua" }, t)
    end)

    it("builds a file target for the right side", function()
      local t, err = target.resolve_file({ side = "right", left_path = "lua/foo.lua", right_path = "lua/bar.lua" })
      assert.is_nil(err)
      assert.are.same({ kind = "file", path = "lua/bar.lua" }, t)
    end)

    it("records no side or line on a file target", function()
      local t, err = target.resolve_file({ side = "left", left_path = "a.lua" })
      assert.is_nil(err)
      assert.is_nil(t.side)
      assert.is_nil(t.line)
    end)
  end)

  describe("resolve_line", function()
    it("builds a line target for the left side", function()
      local t, err = target.resolve_line({ side = "left", left_path = "a.lua" }, 9)
      assert.is_nil(err)
      assert.are.same({ kind = "line", path = "a.lua", side = "left", line = 9 }, t)
    end)

    it("builds a line target for the right side", function()
      local t, err = target.resolve_line({ side = "right", right_path = "b.lua" }, 1)
      assert.is_nil(err)
      assert.are.same({ kind = "line", path = "b.lua", side = "right", line = 1 }, t)
    end)
  end)

  describe("resolve_range", function()
    it("builds a range target", function()
      local t, err = target.resolve_range({ side = "right", right_path = "a.lua" }, 4, 9)
      assert.is_nil(err)
      assert.are.same({ kind = "range", path = "a.lua", side = "right", first = 4, last = 9 }, t)
    end)

    it("normalizes reversed bounds (delegated to model)", function()
      local t, err = target.resolve_range({ side = "left", left_path = "a.lua" }, 9, 4)
      assert.is_nil(err)
      assert.are.same({ kind = "range", path = "a.lua", side = "left", first = 4, last = 9 }, t)
    end)

    it("accepts equal bounds as a degenerate range", function()
      local t, err = target.resolve_range({ side = "left", left_path = "a.lua" }, 7, 7)
      assert.is_nil(err)
      assert.are.same({ kind = "range", path = "a.lua", side = "left", first = 7, last = 7 }, t)
    end)
  end)

  describe("rename paths", function()
    it("keeps old and new paths distinct across sides", function()
      local snap = { side = "left", left_path = "old/name.lua", right_path = "new/name.lua" }

      local lt, lerr = target.resolve_file(snap)
      assert.is_nil(lerr)
      assert.are.same("old/name.lua", lt.path)

      snap.side = "right"
      local rt, rerr = target.resolve_file(snap)
      assert.is_nil(rerr)
      assert.are.same("new/name.lua", rt.path)
    end)

    it("anchors a line target to the correct renamed path", function()
      local lt, lerr = target.resolve_line({ side = "left", left_path = "old/name.lua", right_path = "new/name.lua" }, 3)
      assert.is_nil(lerr)
      assert.are.same("old/name.lua", lt.path)

      local rt, rerr = target.resolve_line({ side = "right", left_path = "old/name.lua", right_path = "new/name.lua" }, 3)
      assert.is_nil(rerr)
      assert.are.same("new/name.lua", rt.path)
    end)
  end)

  describe("invalid side", function()
    it("returns nil, 'not on a diff pane' for every resolver", function()
      local resolvers = {
        function(snap) return target.resolve_file(snap) end,
        function(snap) return target.resolve_line(snap, 3) end,
        function(snap) return target.resolve_range(snap, 3, 5) end,
      }
      for _, side in ipairs({ nil, "old", "new", "", "base", "LEFT", "Right", 0, false }) do
        local snap = { side = side, left_path = "a.lua", right_path = "b.lua" }
        for _, resolve in ipairs(resolvers) do
          local t, err = resolve(snap)
          assert.is_nil(t)
          assert.are.same("not on a diff pane", err)
        end
      end
    end)
  end)

  describe("missing or empty path", function()
    it("returns 'no path for left pane' when the left path is missing", function()
      local t, err = target.resolve_file({ side = "left", right_path = "b.lua" })
      assert.is_nil(t)
      assert.are.same("no path for left pane", err)
    end)

    it("returns 'no path for left pane' when the left path is empty", function()
      local t, err = target.resolve_file({ side = "left", left_path = "" })
      assert.is_nil(t)
      assert.are.same("no path for left pane", err)
    end)

    it("returns 'no path for right pane' when the right path is missing", function()
      local t, err = target.resolve_file({ side = "right", left_path = "a.lua" })
      assert.is_nil(t)
      assert.are.same("no path for right pane", err)
    end)

    it("returns 'no path for right pane' when the right path is empty", function()
      local t, err = target.resolve_file({ side = "right", right_path = "" })
      assert.is_nil(t)
      assert.are.same("no path for right pane", err)
    end)

    it("ignores the other side's path", function()
      local t, err = target.resolve_line({ side = "left", right_path = "b.lua" }, 3)
      assert.is_nil(t)
      assert.are.same("no path for left pane", err)
    end)
  end)

  describe("propagation of model validation errors", function()
    it("propagates the line error for a non-positive line number", function()
      local t, err = target.resolve_line({ side = "left", left_path = "a.lua" }, 0)
      assert.is_nil(t)
      assert.are.same("line target requires a positive one-based line number", err)
    end)

    it("propagates the range error for invalid bounds", function()
      local t, err = target.resolve_range({ side = "right", right_path = "a.lua" }, 0, 3)
      assert.is_nil(t)
      assert.are.same("range target requires positive one-based bounds", err)
    end)
  end)
end)
