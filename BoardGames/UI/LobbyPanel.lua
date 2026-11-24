-- Lobby panel: who has taken a seat, and Start/Leave buttons.
local _, ns = ...
local BG = ns.BG
local UI = BG.UI

local Lobby = {}
UI:RegisterPanel("lobby", Lobby)

local MAX_SEAT_LINES = 8

function Lobby:Create(frame)
  self.title = UI.Text(frame, "GameFontNormalLarge")
  self.title:SetPoint("TOPLEFT", 0, 0)
  self.options = UI.Text(frame, "GameFontHighlightSmall")
  self.options:SetPoint("TOPLEFT", self.title, "BOTTOMLEFT", 0, -6)

  self.seatLines = {}
  for i = 1, MAX_SEAT_LINES do
    local line = UI.Text(frame, "GameFontHighlight")
    line:SetPoint("TOPLEFT", 12, -50 - (i - 1) * 20)
    self.seatLines[i] = line
  end

  self.status = UI.Text(frame, "GameFontNormal", "CENTER")
  self.status:SetPoint("BOTTOM", 0, 40)

  self.start = UI.Button(frame, "Start", 110)
  self.start:SetPoint("BOTTOMRIGHT", 0, 0)
  self.start:SetScript("OnClick", function()
    local ok, why = BG.Session:Start()
    if not ok and why then BG:Print(why) end
  end)

  self.leave = UI.Button(frame, "Leave", 110)
  self.leave:SetPoint("BOTTOMLEFT", 0, 0)
  self.leave:SetScript("OnClick", function() BG.Session:Leave("left the table") end)
end

function Lobby:Refresh()
  local s = BG.Session.current
  if not s then return end
  local game = BG:GetGame(s.gameId)
  self.title:SetText(game and game.name or s.gameId)

  local parts = {}
  for _, opt in ipairs(game and game.options or {}) do
    parts[#parts + 1] = opt.label .. ": " .. tostring(s.options[opt.key])
  end
  self.options:SetText(table.concat(parts, "   "))

  local max = math.min(s.max or 0, MAX_SEAT_LINES)
  for i, line in ipairs(self.seatLines) do
    if i <= max then
      local player = s.seats[i]
      local label = player and UI.SeatLabel(game, i, player) or "|cff808080empty seat|r"
      if player == s.host then label = label .. " |cffffd100(host)|r" end
      line:SetText(i .. ".  " .. label)
      line:Show()
    else
      line:Hide()
    end
  end

  local seated = #s.seats
  if not s.mySeat then
    self.status:SetText("Joining " .. BG.ShortName(s.host) .. "'s table...")
  elseif seated < s.min then
    self.status:SetText("Waiting for players...")
  elseif s.isHost then
    self.status:SetText("Ready. Start when everyone is here.")
  else
    self.status:SetText("Waiting for " .. BG.ShortName(s.host) .. " to start...")
  end
  self.start:SetShown(s.isHost)
  self.start:SetEnabled(s.isHost and seated >= s.min)
  self.leave:SetText(s.isHost and "Cancel" or "Leave")
end
