-- Connect 4 rules. Pure Lua with no WoW API, so it can be tested anywhere.
-- Row 1 is the bottom row; cells is a flat array, 0 = empty, else the seat.
-- View.lua adds CreateView and registers the game.
local _, ns = ...

local C4 = {
  id = "connect4",
  name = "Connect 4",
  description = "Drop discs and line up four in a row.",
  version = 1,
  seats = { min = 2, max = 2 },
  options = {
    { key = "size", label = "Board", choices = { "7x6", "8x7", "9x7" }, default = "7x6" },
  },
}
ns.Connect4 = C4

local DIRECTIONS = { { 0, 1 }, { 1, 0 }, { 1, 1 }, { 1, -1 } }

local function parseSize(size)
  local cols, rows = tostring(size or ""):match("^(%d+)x(%d+)$")
  cols, rows = tonumber(cols), tonumber(rows)
  if not cols or cols < 4 or cols > 12 or rows < 4 or rows > 12 then return 7, 6 end
  return cols, rows
end

function C4.Index(state, row, col)
  return (row - 1) * state.cols + col
end

function C4.At(state, row, col)
  if row < 1 or row > state.rows or col < 1 or col > state.cols then return nil end
  return state.cells[C4.Index(state, row, col)]
end

-- The row a disc dropped into this column would land on, or nil if full.
function C4.DropRow(state, col)
  for row = 1, state.rows do
    if state.cells[C4.Index(state, row, col)] == 0 then return row end
  end
  return nil
end

-- All cells in the longest run of 4+ through (row, col), or nil.
function C4.FindLine(state, row, col)
  local seat = C4.At(state, row, col)
  if not seat or seat == 0 then return nil end
  for _, dir in ipairs(DIRECTIONS) do
    local line = { { row, col } }
    for _, sign in ipairs({ 1, -1 }) do
      local r, c = row + dir[1] * sign, col + dir[2] * sign
      while C4.At(state, r, c) == seat do
        line[#line + 1] = { r, c }
        r, c = r + dir[1] * sign, c + dir[2] * sign
      end
    end
    if #line >= 4 then return line end
  end
  return nil
end

function C4.NewState(numSeats, options)
  local cols, rows = parseSize(options and options.size)
  local cells = {}
  for i = 1, cols * rows do cells[i] = 0 end
  return { cols = cols, rows = rows, cells = cells, turn = 1, moves = 0 }
end

function C4.ActiveSeats(state)
  if state.winner or state.draw then return {} end
  return { state.turn }
end

-- move = { col = n }. Moves arrive from the network, so check everything.
function C4.IsLegalMove(state, seat, move)
  if type(move) ~= "table" then return false, "bad move" end
  local col = move.col
  if type(col) ~= "number" or col ~= math.floor(col) or col < 1 or col > state.cols then
    return false, "no such column"
  end
  if not C4.DropRow(state, col) then return false, "that column is full" end
  return true
end

function C4.ApplyMove(state, seat, move)
  local col = move.col
  local row = C4.DropRow(state, col)
  state.cells[C4.Index(state, row, col)] = seat
  state.moves = state.moves + 1
  local line = C4.FindLine(state, row, col)
  if line then
    state.winner = seat
    state.line = line
  elseif state.moves >= state.rows * state.cols then
    state.draw = true
  else
    state.turn = (seat == 1) and 2 or 1
  end
  return { { kind = "drop", seat = seat, row = row, col = col } }
end

function C4.Result(state)
  if state.winner then return { winners = { state.winner }, line = state.line } end
  if state.draw then return { winners = {} } end
  return nil
end
