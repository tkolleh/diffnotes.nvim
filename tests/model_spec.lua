local model = require("hunknotes.model")

describe("hunknotes.model", function()
  describe("target_file", function()
    it("builds a file target with no side or line", function()
      local t, err = model.target_file("lua/foo.lua")
      assert.is_nil(err)
      assert.are.same({ kind = "file", path = "lua/foo.lua" }, t)
      assert.is_nil(t.side)
      assert.is_nil(t.line)
    end)

    it("rejects empty or non-string paths", function()
      for _, p in ipairs({ "", nil, 42, {} }) do
        local t, err = model.target_file(p)
        assert.is_nil(t)
        assert.are.same("file target requires a non-empty path", err)
      end
    end)
  end)

  describe("target_line", function()
    it("builds a left line target", function()
      local t, err = model.target_line("a.lua", "left", 9)
      assert.is_nil(err)
      assert.are.same({ kind = "line", path = "a.lua", side = "left", line = 9 }, t)
    end)

    it("builds a right line target", function()
      local t, err = model.target_line("a.lua", "right", 1)
      assert.is_nil(err)
      assert.are.same("right", t.side)
      assert.are.same(1, t.line)
    end)

    it("rejects invalid side values", function()
      for _, side in ipairs({ "old", "new", "base", "", nil }) do
        local t, err = model.target_line("a.lua", side, 5)
        assert.is_nil(t)
        assert.are.same("line target requires side 'left' or 'right'", err)
      end
    end)

    it("rejects non-positive or non-integer line numbers", function()
      for _, n in ipairs({ 0, -1, 1.5, nil, "3" }) do
        local t, err = model.target_line("a.lua", "left", n)
        assert.is_nil(t)
        assert.are.same("line target requires a positive one-based line number", err)
      end
    end)
  end)

  describe("target_range", function()
    it("builds a range target", function()
      local t, err = model.target_range("a.lua", "right", 4, 9)
      assert.is_nil(err)
      assert.are.same({ kind = "range", path = "a.lua", side = "right", first = 4, last = 9 }, t)
    end)

    it("normalizes reversed bounds once", function()
      local t, err = model.target_range("a.lua", "left", 9, 4)
      assert.is_nil(err)
      assert.are.same({ kind = "range", path = "a.lua", side = "left", first = 4, last = 9 }, t)
    end)

    it("accepts equal bounds as a degenerate range", function()
      local t, err = model.target_range("a.lua", "left", 7, 7)
      assert.is_nil(err)
      assert.are.same({ kind = "range", path = "a.lua", side = "left", first = 7, last = 7 }, t)
    end)

    it("rejects invalid bounds", function()
      for _, pair in ipairs({ { 0, 3 }, { 2, -1 }, { 1.5, 3 }, { nil, 3 }, { 2, nil } }) do
        local t, err = model.target_range("a.lua", "left", pair[1], pair[2])
        assert.is_nil(t)
        assert.are.same("range target requires positive one-based bounds", err)
      end
    end)
  end)

  describe("normalize_target / is_target", function()
    it("normalizes a reversed range to canonical form", function()
      local got = model.normalize_target({ kind = "range", path = "a", side = "left", first = 9, last = 4 })
      assert.are.same({ kind = "range", path = "a", side = "left", first = 4, last = 9 }, got)
    end)

    it("returns nil for invalid targets", function()
      assert.is_nil(model.normalize_target({ kind = "line", path = "a", side = "left", line = 0 }))
      assert.is_nil(model.normalize_target({ kind = "file", path = "a", side = "left" }))
      assert.is_nil(model.normalize_target({ kind = "bogus" }))
      assert.is_nil(model.normalize_target("nope"))
    end)

    it("does not mutate its input", function()
      local t = { kind = "range", path = "a", side = "right", first = 9, last = 2 }
      model.normalize_target(t)
      assert.are.same(9, t.first)
      assert.are.same(2, t.last)
    end)

    it("is_target accepts canonical and reversed ranges", function()
      assert.is_true(model.is_target({ kind = "range", path = "a", side = "left", first = 4, last = 9 }))
      assert.is_true(model.is_target({ kind = "range", path = "a", side = "left", first = 9, last = 4 }))
      assert.is_false(model.is_target({ kind = "line", path = "a", side = "left" }))
    end)
  end)

  describe("targets_equal", function()
    it("compares equal targets of each kind", function()
      assert.is_true(model.targets_equal(model.target_file("a.lua"), model.target_file("a.lua")))
      assert.is_true(model.targets_equal(
        model.target_line("a.lua", "left", 3), model.target_line("a.lua", "left", 3)))
    end)

    it("treats reversed ranges as equal", function()
      local a = model.target_range("a.lua", "right", 4, 9)
      local b = model.target_range("a.lua", "right", 9, 4)
      assert.is_true(model.targets_equal(a, b))
    end)

    it("distinguishes side, path, kind, and position", function()
      assert.is_false(model.targets_equal(
        model.target_line("a.lua", "left", 3), model.target_line("a.lua", "right", 3)))
      assert.is_false(model.targets_equal(
        model.target_line("a.lua", "left", 3), model.target_line("b.lua", "left", 3)))
      assert.is_false(model.targets_equal(
        model.target_file("a.lua"), model.target_line("a.lua", "left", 3)))
      assert.is_false(model.targets_equal(
        model.target_line("a.lua", "left", 3), model.target_line("a.lua", "left", 4)))
    end)
  end)

  describe("note", function()
    it("builds a note, including multi-line text", function()
      local target = model.target_line("a.lua", "left", 3)
      local n, err = model.note("id-1", "alice", "line one\nline two", target)
      assert.is_nil(err)
      assert.are.same({ id = "id-1", author = "alice", text = "line one\nline two", target = target }, n)
    end)

    it("rejects a missing id or invalid target", function()
      local target = model.target_line("a.lua", "left", 3)
      local t, err = model.note("", "alice", "x", target)
      assert.is_nil(t)
      assert.are.same("note requires a non-empty id", err)
      assert.is_nil(model.note("id", "alice", "x", {}))
    end)

    it("accepts empty author and empty text", function()
      local n, err = model.note("id", "", "", model.target_file("a.lua"))
      assert.is_nil(err)
      assert.are.same("", n.author)
      assert.are.same("", n.text)
    end)
  end)

  describe("notes_at", function()
    it("returns notes sharing a location, preserving duplicates", function()
      local target = model.target_line("a.lua", "left", 3)
      local n1 = model.note("1", "alice", "first", target)
      local n2 = model.note("2", "bob", "second", target)
      local other = model.note("3", "carol", "elsewhere", model.target_line("a.lua", "left", 4))
      local got = model.notes_at({ n1, other, n2 }, target)
      assert.are.same({ n1, n2 }, got)
    end)
  end)

  -- obligation: enum-comparable.Side
  -- obligation: invariant.NoteAnchor.AnchorShapeMatchesKind
  -- obligation: invariant.NoteAnchor.AnchorLinesArePositiveAndOrdered
  -- obligation: entity-fields.NoteAnchor
  -- obligation: entity-optional.NoteAnchor.side
  -- obligation: entity-optional.NoteAnchor.line_start
  -- obligation: entity-optional.NoteAnchor.line_end
  it("keeps every anchor's tagged fields, optional values, and bounds canonical", function()
    local file = model.target_file("a.lua")
    local line = model.target_line("a.lua", "left", 4)
    local range = model.target_range("a.lua", "right", 9, 3)

    assert.are.same({ kind = "file", path = "a.lua" }, file)
    assert.are.same({ kind = "line", path = "a.lua", side = "left", line = 4 }, line)
    assert.are.same({ kind = "range", path = "a.lua", side = "right", first = 3, last = 9 }, range)
    assert.are.same("left", line.side)
    assert.are.same("right", range.side)
    assert.is_nil(file.side)
    assert.is_nil(file.line)
    assert.is_nil(line.first)
    assert.is_nil(line.last)
    assert.is_true(range.first <= range.last)
    assert.is_false(model.is_target({ kind = "file", path = "a.lua", side = "left" }))
    assert.is_false(model.is_target({ kind = "line", path = "a.lua", side = "left", line = 0 }))
  end)
end)
