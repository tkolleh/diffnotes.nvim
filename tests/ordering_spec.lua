local ordering = require("diffnotes.ordering")

local function note(id, created_at, modified_at, resolved)
  return {
    id = id,
    created_at = created_at,
    modified_at = modified_at,
    resolved = resolved == true,
  }
end

describe("diffnotes.ordering", function()
  it("orders recency descending and id ascending without sinking resolved notes", function()
    local older = note("b", 100)
    local tied_a = note("a", 200, nil, true)
    local tied_c = note("c", 200)
    local modified = note("d", 150, 300)
    local input = { older, tied_c, modified, tied_a }
    local original_first = input[1]

    local ordered = ordering.order_notes(input)
    assert.are.same({ "d", "a", "c", "b" }, vim.tbl_map(function(n)
      return n.id
    end, ordered))
    assert.are.same(original_first, input[1])
    assert.are.same("c", input[2].id)
  end)

  it("uses creation time when modification is absent", function()
    local ordered = ordering.order_notes({ note("old", 100), note("new", 200) })
    assert.are.same({ "new", "old" }, vim.tbl_map(function(n)
      return n.id
    end, ordered))
  end)
end)
