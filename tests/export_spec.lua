local m = require("hunknotes.model")
local exporter = require("hunknotes.export")

describe("hunknotes.export", function()
  describe("empty input", function()
    it("renders only the header for no notes", function()
      assert.are.same("# Diff notes\n", exporter.export({}))
    end)
  end)

  describe("labels", function()
    it("renders a file label", function()
      local notes = { m.note("1", "alice", "text", m.target_file("a.lua")) }
      assert.are.same("# Diff notes\n\n## a.lua\n- **file** (alice)\n  text\n", exporter.export(notes))
    end)

    it("renders a left line label", function()
      local notes = { m.note("1", "alice", "text", m.target_line("a.lua", "left", 9)) }
      assert.are.same("# Diff notes\n\n## a.lua\n- **left line 9** (alice)\n  text\n", exporter.export(notes))
    end)

    it("renders a right line label", function()
      local notes = { m.note("1", "bob", "text", m.target_line("a.lua", "right", 1)) }
      assert.are.same("# Diff notes\n\n## a.lua\n- **right line 1** (bob)\n  text\n", exporter.export(notes))
    end)

    it("renders a range label", function()
      local notes = { m.note("1", "carol", "text", m.target_range("b.lua", "right", 4, 9)) }
      assert.are.same("# Diff notes\n\n## b.lua\n- **right range 4-9** (carol)\n  text\n", exporter.export(notes))
    end)

    it("normalizes a reversed range to ascending bounds in the label", function()
      local notes = { m.note("1", "carol", "text", m.target_range("b.lua", "right", 9, 4)) }
      assert.are.same("# Diff notes\n\n## b.lua\n- **right range 4-9** (carol)\n  text\n", exporter.export(notes))
    end)
  end)

  describe("text rendering", function()
    it("indents each text line by two spaces", function()
      local notes = { m.note("1", "alice", "first\nsecond", m.target_file("a.lua")) }
      assert.are.same("# Diff notes\n\n## a.lua\n- **file** (alice)\n  first\n  second\n", exporter.export(notes))
    end)

    it("emits no continuation lines for empty text", function()
      local notes = { m.note("1", "alice", "", m.target_file("a.lua")) }
      assert.are.same("# Diff notes\n\n## a.lua\n- **file** (alice)\n", exporter.export(notes))
    end)
  end)

  describe("deterministic ordering", function()
    it("sorts by path, then side, then position, then id", function()
      local notes = {
        m.note("n1", "a", "", m.target_file("z.lua")),
        m.note("n2", "a", "", m.target_line("a.lua", "right", 2)),
        m.note("n3", "a", "", m.target_file("a.lua")),
        m.note("n4", "a", "", m.target_line("a.lua", "left", 7)),
        m.note("n5", "a", "", m.target_range("a.lua", "left", 3, 5)),
        m.note("n6", "a", "", m.target_line("a.lua", "left", 1)),
        m.note("n7", "a", "", m.target_line("a.lua", "right", 1)),
        m.note("n9", "a", "", m.target_line("a.lua", "left", 7)),
        m.note("n8", "a", "", m.target_line("a.lua", "left", 7)),
      }
      local expected = "# Diff notes\n"
        .. "\n## a.lua\n"
        .. "- **file** (a)\n"
        .. "- **left line 1** (a)\n"
        .. "- **left range 3-5** (a)\n"
        .. "- **left line 7** (a)\n"
        .. "- **left line 7** (a)\n"
        .. "- **left line 7** (a)\n"
        .. "- **right line 1** (a)\n"
        .. "- **right line 2** (a)\n"
        .. "\n## z.lua\n"
        .. "- **file** (a)\n"
      assert.are.same(expected, exporter.export(notes))
    end)

    it("uses id as the final tie-breaker for identical locations", function()
      local notes = {
        m.note("c", "a", "", m.target_line("a.lua", "left", 3)),
        m.note("a", "a", "", m.target_line("a.lua", "left", 3)),
        m.note("b", "a", "", m.target_line("a.lua", "left", 3)),
      }
      local expected = "# Diff notes\n"
        .. "\n## a.lua\n"
        .. "- **left line 3** (a)\n"
        .. "- **left line 3** (a)\n"
        .. "- **left line 3** (a)\n"
      assert.are.same(expected, exporter.export(notes))
    end)
  end)

  describe("reference example", function()
    it("matches the documented output byte-for-byte", function()
      local notes = {
        m.note("1", "alice", "first", m.target_line("a.lua", "left", 3)),
        m.note("2", "bob", "second", m.target_line("a.lua", "left", 4)),
        m.note("3", "carol", "multi\nline", m.target_range("b.lua", "right", 9, 4)),
      }
      local expected = "# Diff notes\n"
        .. "\n## a.lua\n"
        .. "- **left line 3** (alice)\n"
        .. "  first\n"
        .. "- **left line 4** (bob)\n"
        .. "  second\n"
        .. "\n## b.lua\n"
        .. "- **right range 4-9** (carol)\n"
        .. "  multi\n"
        .. "  line\n"
      assert.are.same(expected, exporter.export(notes))
    end)
  end)
end)
