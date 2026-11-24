-- Connect 4 board view: hover a column to preview, click to drop, with a
-- falling-disc animation and the winning line highlighted.
local _, ns = ...
local BG = ns.BG
local UI, Util = BG.UI, BG.Util
local C4 = ns.Connect4

local COLORS = { { 0.86, 0.13, 0.13 }, { 0.98, 0.82, 0.10 } }
local NAMES = { "Red", "Yellow" }
local BOARD = { 0.08, 0.22, 0.62 }
local HOLE = { 0.03, 0.04, 0.10 }
local DISC = UI.MEDIA .. "disc"
local AREA_WIDTH, AREA_HEIGHT = 420, 320

function C4.SeatColor(seat) return COLORS[seat] end
function C4.SeatName(seat) return NAMES[seat] end

local View = {}
View.__index = View

function C4.CreateView(parent, ctx)
  local self = setmetatable({ ctx = ctx }, View)
  self.frame = CreateFrame("Frame", nil, parent)
  self.frame:SetAllPoints()
  return self
end

function View:Build(state)
  local cols, rows = state.cols, state.rows
  local size = math.floor(math.min(AREA_WIDTH / cols, AREA_HEIGHT / (rows + 1), 48))
  self.cols, self.rows, self.cellSize = cols, rows, size

  local board = BG.GridBoard.Create(self.frame, cols, rows, size)
  board.frame:SetPoint("BOTTOM", self.frame, "BOTTOM", 0, 8)
  board.onClick = function(_, col) self:Click(col) end
  board.onEnter = function(_, col) self:SetHoverColumn(col) end
  board.onLeave = function() self:SetHoverColumn(nil) end
  for row = 1, rows do
    for col = 1, cols do board:SetCellColor(row, col, BOARD[1], BOARD[2], BOARD[3]) end
  end
  self.board = board

  local backing = self.frame:CreateTexture(nil, "BACKGROUND")
  backing:SetColorTexture(BOARD[1] * 0.7, BOARD[2] * 0.7, BOARD[3] * 0.7, 1)
  backing:SetPoint("TOPLEFT", board.frame, "TOPLEFT", -6, 6)
  backing:SetPoint("BOTTOMRIGHT", board.frame, "BOTTOMRIGHT", 6, -6)

  -- Preview disc shown above the hovered column.
  self.ghost = self.frame:CreateTexture(nil, "ARTWORK")
  self.ghost:SetTexture(DISC)
  self.ghost:SetSize(size - 6, size - 6)
  self.ghost:Hide()

  -- The falling disc sits on a frame above the cells so it draws over them.
  self.animFrame = CreateFrame("Frame", nil, board.frame)
  self.animFrame:SetAllPoints()
  self.animFrame:SetFrameLevel(board.frame:GetFrameLevel() + 10)
  self.falling = self.animFrame:CreateTexture(nil, "OVERLAY")
  self.falling:SetTexture(DISC)
  self.falling:SetSize(size - 6, size - 6)
  self.falling:Hide()
end

function View:IsMyTurn()
  local s = self.session
  return s and s.status == "playing" and s.mySeat ~= nil
      and Util.IndexOf(s.active or {}, s.mySeat) ~= nil
end

function View:DrawCell(row, col, forceEmpty)
  local seat = self.session.view.cells[C4.Index(self.session.view, row, col)]
  local color = (not forceEmpty and seat ~= 0) and COLORS[seat] or HOLE
  self.board:SetPiece(row, col, DISC, color[1], color[2], color[3], 1)
end

function View:StopAnimation()
  self.animFrame:SetScript("OnUpdate", nil)
  self.falling:Hide()
end

function View:Animate(drop)
  local size = self.cellSize
  local x = (drop.col - 1) * size + 3
  local startY = self.rows * size + 6
  local endY = (drop.row - 1) * size + 3
  local duration = 0.12 + 0.035 * (self.rows - drop.row + 1)
  local color = COLORS[drop.seat]
  local elapsed = 0
  self.falling:SetVertexColor(color[1], color[2], color[3], 1)
  self.falling:SetPoint("BOTTOMLEFT", self.animFrame, "BOTTOMLEFT", x, startY)
  self.falling:Show()
  self.animFrame:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    local t = math.min(1, elapsed / duration)
    self.falling:SetPoint("BOTTOMLEFT", self.animFrame, "BOTTOMLEFT", x, startY + (endY - startY) * t * t)
    if t >= 1 then
      self:StopAnimation()
      self:DrawCell(drop.row, drop.col)
    end
  end)
end

function View:Render(s)
  local state = s.view
  if not self.board then self:Build(state) end
  self:StopAnimation()
  self.session = s
  self.pending = false

  -- Animate only a move we saw happen, not a board loaded later.
  local drop
  if self.lastSeq and s.seq == self.lastSeq + 1 and s.last and s.last.e then
    for _, event in ipairs(s.last.e) do
      if event.kind == "drop" then drop = event end
    end
  end
  self.lastSeq = s.seq

  for row = 1, self.rows do
    for col = 1, self.cols do
      self:DrawCell(row, col, drop and drop.row == row and drop.col == col)
    end
  end

  self.board:ClearGlows()
  local line = s.result and s.result.line
  if line then
    for _, cell in ipairs(line) do self.board:SetGlow(cell[1], cell[2], true) end
  end

  if drop then self:Animate(drop) end
  self:SetHoverColumn(self.hoverCol)
end

function View:SetHoverColumn(col)
  if self.hoverCol then
    for row = 1, self.rows do self.board:SetHover(row, self.hoverCol, false) end
  end
  self.hoverCol = col
  local state = self.session and self.session.view
  if not (col and state and self:IsMyTurn() and C4.DropRow(state, col)) then
    self.ghost:Hide()
    return
  end
  for row = 1, self.rows do self.board:SetHover(row, col, true) end
  local color = COLORS[self.session.mySeat]
  local x = self.board:CellOffset(1, col)
  self.ghost:SetVertexColor(color[1], color[2], color[3], 0.6)
  self.ghost:ClearAllPoints()
  self.ghost:SetPoint("BOTTOMLEFT", self.board.frame, "TOPLEFT", x + 3, 10)
  self.ghost:Show()
end

function View:Click(col)
  if self.pending or not self:IsMyTurn() then return end
  if not C4.DropRow(self.session.view, col) then return end
  self.pending = true -- ignore double clicks until the host answers
  self.ctx:SubmitMove({ col = col })
end

function View:Release()
  if self.animFrame then self:StopAnimation() end
  self.frame:Hide()
end

BG:RegisterGame(C4)

-- A rejected move should unlock the board again.
BG:On("MOVE_REJECTED", function()
  local panel = BG.UI.panels.game
  local view = panel and panel.view
  if view and view.pending ~= nil then view.pending = false end
end)
