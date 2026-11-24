-- Reusable grid board for Connect 4, draughts, chess and the like.
-- Row 1 is the bottom row and column 1 the left column, unless flipped
-- (so the second player can see the board from their side).
--
--   local board = BG.GridBoard.Create(parent, cols, rows, cellSize)
--   board.onClick / onEnter / onLeave = function(row, col) ... end
--   board:SetCellColor(row, col, r, g, b[, a])
--   board:SetPiece(row, col, texture[, r, g, b, a, inset])   texture nil hides
--   board:SetGlow(row, col, on[, r, g, b, a])
--   board:SetHover(row, col, on)
--   board:CellOffset(row, col) -> x, y of the cell's bottom-left corner
local _, ns = ...
local BG = ns.BG

local GridBoard = {}
GridBoard.__index = GridBoard
BG.GridBoard = GridBoard

function GridBoard.Create(parent, cols, rows, cellSize)
  local self = setmetatable({
    cols = cols, rows = rows, cellSize = cellSize, cells = {}, flipped = false,
  }, GridBoard)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(cols * cellSize, rows * cellSize)
  self.frame = frame

  for row = 1, rows do
    self.cells[row] = {}
    for col = 1, cols do
      local cell = CreateFrame("Button", nil, frame)
      cell:SetSize(cellSize, cellSize)
      cell.bg = cell:CreateTexture(nil, "BACKGROUND")
      cell.bg:SetAllPoints()
      cell.glow = cell:CreateTexture(nil, "BORDER")
      cell.glow:SetPoint("TOPLEFT", 1, -1)
      cell.glow:SetPoint("BOTTOMRIGHT", -1, 1)
      cell.glow:SetBlendMode("ADD")
      cell.glow:Hide()
      cell.piece = cell:CreateTexture(nil, "ARTWORK")
      cell.piece:Hide()
      cell.hover = cell:CreateTexture(nil, "OVERLAY")
      cell.hover:SetAllPoints()
      cell.hover:SetColorTexture(1, 1, 1, 0.1)
      cell.hover:Hide()
      cell:RegisterForClicks("LeftButtonUp")
      cell:SetScript("OnClick", function() if self.onClick then self.onClick(row, col) end end)
      cell:SetScript("OnEnter", function() if self.onEnter then self.onEnter(row, col) end end)
      cell:SetScript("OnLeave", function() if self.onLeave then self.onLeave(row, col) end end)
      self.cells[row][col] = cell
    end
  end
  self:Layout()
  return self
end

function GridBoard:CellOffset(row, col)
  local x = self.flipped and (self.cols - col) or (col - 1)
  local y = self.flipped and (self.rows - row) or (row - 1)
  return x * self.cellSize, y * self.cellSize
end

function GridBoard:Layout()
  for row = 1, self.rows do
    for col = 1, self.cols do
      local cell = self.cells[row][col]
      local x, y = self:CellOffset(row, col)
      cell:ClearAllPoints()
      cell:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", x, y)
    end
  end
end

function GridBoard:SetFlipped(flipped)
  flipped = not not flipped
  if self.flipped == flipped then return end
  self.flipped = flipped
  self:Layout()
end

function GridBoard:Cell(row, col)
  return self.cells[row] and self.cells[row][col]
end

function GridBoard:SetCellColor(row, col, r, g, b, a)
  self.cells[row][col].bg:SetColorTexture(r, g, b, a or 1)
end

function GridBoard:SetPiece(row, col, texture, r, g, b, a, inset)
  local piece = self.cells[row][col].piece
  if not texture then
    piece:Hide()
    return
  end
  inset = inset or 3
  piece:SetTexture(texture)
  piece:SetVertexColor(r or 1, g or 1, b or 1, a or 1)
  piece:ClearAllPoints()
  piece:SetPoint("TOPLEFT", inset, -inset)
  piece:SetPoint("BOTTOMRIGHT", -inset, inset)
  piece:Show()
end

function GridBoard:SetGlow(row, col, on, r, g, b, a)
  local glow = self.cells[row][col].glow
  if not on then
    glow:Hide()
    return
  end
  glow:SetColorTexture(r or 1, g or 0.85, b or 0.2, a or 0.6)
  glow:Show()
end

function GridBoard:SetHover(row, col, on)
  self.cells[row][col].hover:SetShown(on)
end

function GridBoard:ClearGlows()
  for row = 1, self.rows do
    for col = 1, self.cols do self.cells[row][col].glow:Hide() end
  end
end
