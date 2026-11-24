-- Game panel: generic status line and buttons around the game's own view.
local _, ns = ...
local BG = ns.BG
local UI, Util = BG.UI, BG.Util

local Panel = {}
UI:RegisterPanel("game", Panel)

local function seatLabel(s, game, seat)
  if seat == s.mySeat then return "You" end
  return UI.SeatLabel(game, seat, s.seats[seat])
end

local function joinLabels(s, game, seats)
  local labels = {}
  for i, seat in ipairs(seats) do labels[i] = seatLabel(s, game, seat) end
  return table.concat(labels, ", ")
end

function Panel.StatusText(s, game)
  if s.status == "finished" then
    local result = s.result or {}
    local winners = result.winners or {}
    local prefix = ""
    if result.resigned then
      prefix = seatLabel(s, game, result.resigned) .. " " .. (result.why or "resigned") .. ". "
    end
    if #winners == 0 then return prefix .. "It's a draw." end
    if #winners == 1 and winners[1] == s.mySeat then return prefix .. "You win!" end
    return prefix .. joinLabels(s, game, winners) .. (#winners == 1 and " wins." or " win.")
  end
  if Util.IndexOf(s.active or {}, s.mySeat) then
    local mine = game.SeatName and game.SeatName(s.mySeat)
    return "Your turn" .. (mine and (" (" .. UI.SeatLabel(game, s.mySeat, mine) .. ")") or "")
  end
  if not s.active or #s.active == 0 then return "Waiting..." end
  return "Waiting for " .. joinLabels(s, game, s.active) .. "..."
end

function Panel:Create(frame)
  self.status = UI.Text(frame, "GameFontNormalLarge", "CENTER")
  self.status:SetPoint("TOP", 0, 0)
  self.status:SetWidth(440)

  self.notice = UI.Text(frame, "GameFontRedSmall", "CENTER")
  self.notice:SetPoint("TOP", self.status, "BOTTOM", 0, -4)

  self.viewArea = CreateFrame("Frame", nil, frame)
  self.viewArea:SetPoint("TOPLEFT", 0, -40)
  self.viewArea:SetPoint("BOTTOMRIGHT", 0, 30)

  self.leave = UI.Button(frame, "Leave", 100)
  self.leave:SetPoint("BOTTOMLEFT", 0, 0)
  -- Leaving mid-game counts as resigning; the host ending it closes it.
  self.leave:SetScript("OnClick", function() BG.Session:Leave("left the table") end)

  self.resign = UI.Button(frame, "Resign", 100)
  self.resign:SetPoint("BOTTOM", 0, 0)
  self.resign:SetScript("OnClick", function() BG.Session:Resign() end)

  self.rematch = UI.Button(frame, "Rematch", 100)
  self.rematch:SetPoint("BOTTOMRIGHT", 0, 0)
  self.rematch:SetScript("OnClick", function()
    local ok, why = BG.Session:Rematch()
    if not ok and why then BG:Print(why) end
  end)
end

function Panel:ReleaseView()
  if self.view and self.view.Release then self.view:Release() end
  if self.view and self.view.frame then self.view.frame:Hide() end
  self.view, self.viewSid = nil, nil
end

function Panel:Refresh()
  local s = BG.Session.current
  if not s then return end
  local game = BG:GetGame(s.gameId)
  if self.viewSid ~= s.sid then
    self:ReleaseView()
    local ctx = {
      game = game,
      SubmitMove = function(_, move) BG.Session:SubmitMove(move) end,
    }
    self.view = game.CreateView(self.viewArea, ctx)
    self.viewSid = s.sid
  end
  if s.view then self.view:Render(s) end

  self.status:SetText(Panel.StatusText(s, game))
  local playing = s.status == "playing"
  self.resign:SetShown(playing and s.mySeat ~= nil)
  self.rematch:SetShown(s.isHost and s.status == "finished")
  if s.isHost then
    self.leave:SetText(playing and "End game" or "Close")
  else
    self.leave:SetText("Leave")
  end
end

local noticeToken = 0
local function showNotice(text)
  if not Panel.notice then return end
  noticeToken = noticeToken + 1
  local token = noticeToken
  Panel.notice:SetText(text)
  BG.After(3, function()
    if token == noticeToken then Panel.notice:SetText("") end
  end)
end

BG:On("MOVE_REJECTED", function(_, why)
  showNotice(why or "Move refused")
  if SOUNDKIT and SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST then PlaySound(SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST) end
end)

BG:On("SESSION_ENDED", function() Panel:ReleaseView() end)

-- Open the window when a game starts, and nudge the player when it's their
-- turn while the window is closed.
local lastRound, lastPrompt
BG:On("SESSION_UPDATED", function(s, reason)
  if reason ~= "state" or not s or s.status ~= "playing" or not s.mySeat then return end
  local key = s.sid .. "#" .. tostring(s.round)
  if key ~= lastRound then
    lastRound = key
    UI:Show()
    return
  end
  local shown = UI.frame and UI.frame:IsShown()
  if not shown and Util.IndexOf(s.active or {}, s.mySeat) and lastPrompt ~= s.seq then
    lastPrompt = s.seq
    local game = BG:GetGame(s.gameId)
    BG:Print("Your turn in " .. game.name .. ". Type /bgames to open the board.")
  end
end)
