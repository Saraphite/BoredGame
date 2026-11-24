local H = ...
local ns = H.LoadPure({ "Core/Util.lua", "Games/Connect4/Rules.lua" })
local C4 = ns.Connect4

local function play(state, cols)
  local events
  for _, col in ipairs(cols) do
    local seat = state.turn
    H.ok(C4.IsLegalMove(state, seat, { col = col }), "column " .. col .. " should be legal")
    events = C4.ApplyMove(state, seat, { col = col })
  end
  return events
end

local function at(state, row, col)
  return state.cells[C4.Index(state, row, col)]
end

return {
  { "new board is empty and seat 1 starts", function()
    local s = C4.NewState(2, { size = "7x6" })
    H.eq(s.cols, 7, "cols")
    H.eq(s.rows, 6, "rows")
    H.eq(#s.cells, 42, "cells")
    H.eq(C4.ActiveSeats(s)[1], 1, "first seat")
    H.eq(C4.Result(s), nil, "no result yet")
  end },

  { "board size option, with a safe fallback", function()
    local s = C4.NewState(2, { size = "9x7" })
    H.eq(s.cols, 9, "cols")
    H.eq(s.rows, 7, "rows")
    s = C4.NewState(2, { size = "banana" })
    H.eq(s.cols, 7, "fallback cols")
    s = C4.NewState(2, {})
    H.eq(s.rows, 6, "default rows")
  end },

  { "discs stack and turns alternate", function()
    local s = C4.NewState(2, {})
    local events = play(s, { 4 })
    H.eq(events[1].row, 1, "first disc lands on row 1")
    events = play(s, { 4 })
    H.eq(events[1].row, 2, "second disc stacks on row 2")
    H.eq(at(s, 1, 4), 1, "seat 1 disc")
    H.eq(at(s, 2, 4), 2, "seat 2 disc")
    H.eq(C4.ActiveSeats(s)[1], 1, "back to seat 1")
  end },

  { "rejects bad and impossible moves", function()
    local s = C4.NewState(2, {})
    for _, move in ipairs({ { col = 0 }, { col = 8 }, { col = "3" }, { col = 1.5 }, {}, "x" }) do
      H.eq((C4.IsLegalMove(s, 1, move)), false, "bad move accepted")
    end
    H.eq((C4.IsLegalMove(s, 1, nil)), false, "nil move accepted")
    play(s, { 1, 1, 1, 1, 1, 1 })
    local ok, why = C4.IsLegalMove(s, 1, { col = 1 })
    H.eq(ok, false, "full column accepted")
    H.eq(why, "that column is full", "reason")
  end },

  { "vertical win", function()
    local s = C4.NewState(2, {})
    play(s, { 1, 2, 1, 2, 1, 2, 1 })
    local r = C4.Result(s)
    H.ok(r, "should be over")
    H.eq(r.winners[1], 1, "seat 1 wins")
    H.eq(#r.line, 4, "four in the line")
    H.eq(#C4.ActiveSeats(s), 0, "nobody moves after a win")
  end },

  { "horizontal win for seat 2", function()
    local s = C4.NewState(2, {})
    play(s, { 1, 4, 1, 5, 2, 6, 1, 7 })
    H.eq(C4.Result(s).winners[1], 2, "seat 2 wins")
  end },

  { "diagonal wins in both directions", function()
    -- Rising: seat 1 at (1,1) (2,2) (3,3) (4,4)
    local s = C4.NewState(2, {})
    play(s, { 1, 2, 2, 3, 3, 4, 3, 4, 4, 7, 4 })
    H.eq(C4.Result(s).winners[1], 1, "rising diagonal")
    -- Falling: seat 1 at (1,7) (2,6) (3,5) (4,4)
    s = C4.NewState(2, {})
    play(s, { 7, 6, 6, 5, 5, 4, 5, 4, 4, 1, 4 })
    H.eq(C4.Result(s).winners[1], 1, "falling diagonal")
  end },

  { "a five-in-a-row line is highlighted whole", function()
    local s = C4.NewState(2, {})
    play(s, { 1, 1, 2, 2, 4, 4, 5, 5, 3 })
    local r = C4.Result(s)
    H.eq(r.winners[1], 1, "seat 1 wins")
    H.eq(#r.line, 5, "all five cells")
  end },

  { "a full board with no line is a draw", function()
    local s = C4.NewState(2, {})
    -- Columns 1122112 on odd rows and the opposite on even rows never
    -- make four in any direction.
    local base = { 1, 1, 2, 2, 1, 1, 2 }
    for row = 1, 6 do
      for col = 1, 7 do
        local v = base[col]
        if row % 2 == 0 then v = 3 - v end
        s.cells[C4.Index(s, row, col)] = v
      end
    end
    s.cells[C4.Index(s, 6, 7)] = 0
    s.moves = 41
    s.turn = 1
    C4.ApplyMove(s, 1, { col = 7 })
    local r = C4.Result(s)
    H.ok(r, "should be over")
    H.eq(#r.winners, 0, "nobody wins")
  end },
}
