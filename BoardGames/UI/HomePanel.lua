-- Home panel: pick a game and its options, invite the group, or join an
-- open table someone else has set up.
local _, ns = ...
local BG = ns.BG
local UI, Util = BG.UI, BG.Util

local Home = {}
UI:RegisterPanel("home", Home)

local MAX_OPTIONS = 4
local MAX_TABLES = 4
local chosenOptions = {} -- gameId -> { key = value }

local ROW_BACKDROP = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

local function createGameRow(panel, parent, gameId, y)
  local row = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  row:SetSize(440, 40)
  row:SetPoint("TOPLEFT", 0, y)
  row:SetBackdrop(ROW_BACKDROP)
  row.name = UI.Text(row, "GameFontNormal")
  row.name:SetPoint("TOPLEFT", 8, -6)
  row.desc = UI.Text(row, "GameFontHighlightSmall")
  row.desc:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
  row.record = UI.Text(row, "GameFontHighlightSmall", "RIGHT")
  row.record:SetPoint("RIGHT", -8, 0)
  row.gameId = gameId
  row:SetScript("OnClick", function()
    panel.selected = gameId
    panel:Refresh()
  end)
  return row
end

function Home:Create(frame)
  local header = UI.Text(frame, "GameFontNormal")
  header:SetPoint("TOPLEFT", 0, 0)
  header:SetText("Choose a game")

  self.rows = {}
  local y = -20
  for i, id in ipairs(BG.gameOrder) do
    self.rows[i] = createGameRow(self, frame, id, y)
    y = y - 44
  end

  self.optionButtons = {}
  for i = 1, MAX_OPTIONS do
    local button = UI.Button(frame, "", 140)
    button:SetPoint("TOPLEFT", ((i - 1) % 3) * 148, y - 6 - math.floor((i - 1) / 3) * 26)
    button:SetScript("OnClick", function(b) Home:CycleOption(b.opt) end)
    self.optionButtons[i] = button
  end
  y = y - 6 - math.ceil(MAX_OPTIONS / 3) * 26

  self.invite = UI.Button(frame, "Invite group", 140)
  self.invite:SetPoint("TOPLEFT", 0, y - 8)
  self.invite:SetScript("OnClick", function()
    local ok, why = BG.Session:Host(Home.selected, chosenOptions[Home.selected])
    if not ok then BG:Print("Can't start a table: " .. tostring(why)) end
  end)
  self.hint = UI.Text(frame, "GameFontDisable")
  self.hint:SetPoint("LEFT", self.invite, "RIGHT", 10, 0)

  -- Open tables, anchored to the bottom of the panel.
  self.tableRows = {}
  for i = MAX_TABLES, 1, -1 do
    local row = CreateFrame("Frame", nil, frame)
    row:SetSize(440, 24)
    row:SetPoint("BOTTOMLEFT", 0, (MAX_TABLES - i) * 26)
    row.join = UI.Button(row, "Join", 70)
    row.join:SetPoint("RIGHT")
    row.join:SetScript("OnClick", function(b)
      local ok, why = BG.Session:Join(b.sid)
      if not ok then BG:Print("Can't join: " .. tostring(why)) end
    end)
    row.text = UI.Text(row, "GameFontHighlight")
    row.text:SetPoint("LEFT", 4, 0)
    row.why = UI.Text(row, "GameFontRedSmall", "RIGHT")
    row.why:SetPoint("RIGHT", row.join, "LEFT", -8, 0)
    self.tableRows[i] = row
  end
  local tablesHeader = UI.Text(frame, "GameFontNormal")
  tablesHeader:SetPoint("BOTTOMLEFT", 0, MAX_TABLES * 26 + 4)
  tablesHeader:SetText("Open tables in your group")
  self.noTables = UI.Text(frame, "GameFontDisable")
  self.noTables:SetPoint("TOPLEFT", tablesHeader, "BOTTOMLEFT", 4, -8)
  self.noTables:SetText("None right now.")
end

function Home:CycleOption(opt)
  local game = BG:GetGame(self.selected)
  if not (game and opt) then return end
  local chosen = chosenOptions[game.id]
  local current = BG:ResolveOptions(game, chosen)[opt.key]
  local index = Util.IndexOf(opt.choices, current) or 0
  chosen[opt.key] = opt.choices[index % #opt.choices + 1]
  self:Refresh()
end

function Home:Refresh()
  if not BG:GetGame(self.selected or "") then self.selected = BG.gameOrder[1] end
  local game = self.selected and BG:GetGame(self.selected)

  for _, row in ipairs(self.rows) do
    local g = BG:GetGame(row.gameId)
    row.name:SetText(g.name)
    row.desc:SetText(g.description or "")
    local stats = BG.db.stats[g.id]
    row.record:SetText(stats and string.format("W %d   L %d   D %d", stats.w, stats.l, stats.d) or "")
    if row.gameId == self.selected then
      row:SetBackdropColor(0.2, 0.4, 0.8, 0.35)
      row:SetBackdropBorderColor(1, 0.82, 0, 0.9)
    else
      row:SetBackdropColor(0, 0, 0, 0.3)
      row:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.6)
    end
  end

  local resolved = {}
  if game then
    chosenOptions[game.id] = chosenOptions[game.id] or {}
    resolved = BG:ResolveOptions(game, chosenOptions[game.id])
  end
  for i, button in ipairs(self.optionButtons) do
    local opt = game and game.options[i]
    button.opt = opt
    if opt then
      button:SetText(opt.label .. ": " .. tostring(resolved[opt.key]))
      button:Show()
    else
      button:Hide()
    end
  end

  local grouped = BG.GroupChannel() ~= nil
  self.invite:SetEnabled(grouped and game ~= nil)
  self.hint:SetText(grouped and "" or "Join a party to invite players.")

  local invites = {}
  for _, invite in pairs(BG.Session.invites) do invites[#invites + 1] = invite end
  table.sort(invites, function(a, b) return a.sid < b.sid end)
  for i, row in ipairs(self.tableRows) do
    local invite = invites[i]
    if invite then
      local g = BG:GetGame(invite.g)
      row.text:SetText(BG.ShortName(invite.host) .. " - " .. (g and g.name or invite.g))
      local ok, why = BG.Session:CheckCompatible(invite)
      row.join.sid = invite.sid
      row.join:SetEnabled(ok)
      row.why:SetText(ok and "" or why)
      row:Show()
    else
      row:Hide()
    end
  end
  self.noTables:SetShown(#invites == 0)
end

BG:RegisterEvent("GROUP_ROSTER_UPDATE", function() UI:Refresh() end)
