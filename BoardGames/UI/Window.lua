-- Main window: a movable frame with three panels (home, lobby, game) and the
-- shared widget helpers the panels use. The panel shown follows the session.
local _, ns = ...
local BG = ns.BG

local UI = {}
BG.UI = UI
UI.panels = {}

UI.WIDTH, UI.HEIGHT = 480, 470
UI.MEDIA = "Interface\\AddOns\\" .. BG.ADDON_NAME .. "\\Media\\"

---------------------------------------------------------------------------
-- Widget helpers
---------------------------------------------------------------------------
function UI.Button(parent, text, width)
  local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  button:SetSize(width or 110, 22)
  button:SetText(text)
  return button
end

function UI.Text(parent, template, justify)
  local text = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
  text:SetJustifyH(justify or "LEFT")
  return text
end

-- Color a player name by seat, using the game's seat colors if it has them.
function UI.SeatLabel(game, seat, name)
  local label = BG.ShortName(name)
  local color = game and game.SeatColor and game.SeatColor(seat)
  if color then
    label = string.format("|cff%02x%02x%02x%s|r", color[1] * 255, color[2] * 255, color[3] * 255, label)
  end
  return label
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local BACKDROP = {
  bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
  edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true, tileSize = 32, edgeSize = 32,
  insets = { left = 11, right = 12, top = 12, bottom = 11 },
}

function UI:Create()
  if self.frame then return self.frame end
  local frame = CreateFrame("Frame", "BoardGamesFrame", UIParent,
    BackdropTemplateMixin and "BackdropTemplate" or nil)
  frame:SetSize(self.WIDTH, self.HEIGHT)
  frame:SetBackdrop(BACKDROP)
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    local point, _, relPoint, x, y = f:GetPoint()
    BG.db.ui.point = { point, relPoint, x, y }
  end)
  local saved = BG.db.ui.point
  if saved then
    frame:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
  else
    frame:SetPoint("CENTER")
  end
  frame:Hide()
  tinsert(UISpecialFrames, "BoardGamesFrame") -- Escape closes it

  local title = UI.Text(frame, "GameFontNormalLarge", "CENTER")
  title:SetPoint("TOP", 0, -18)
  title:SetText("Board Games")

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  local content = CreateFrame("Frame", nil, frame)
  content:SetPoint("TOPLEFT", 20, -44)
  content:SetPoint("BOTTOMRIGHT", -20, 18)
  self.content = content
  self.frame = frame

  for _, panel in pairs(self.panels) do
    panel.frame = CreateFrame("Frame", nil, content)
    panel.frame:SetAllPoints()
    panel.frame:Hide()
    panel:Create(panel.frame)
  end
  frame:SetScript("OnShow", function() UI:Refresh() end)
  return frame
end

function UI:RegisterPanel(name, panel)
  self.panels[name] = panel
end

function UI:CurrentPanelName()
  local s = BG.Session.current
  if not s then return "home" end
  if s.status == "lobby" then return "lobby" end
  return "game"
end

function UI:Refresh()
  if not (self.frame and self.frame:IsShown()) then return end
  local wanted = self:CurrentPanelName()
  for name, panel in pairs(self.panels) do
    if name == wanted then
      panel.frame:Show()
      panel:Refresh()
    else
      panel.frame:Hide()
    end
  end
end

function UI:Show()
  self:Create():Show()
end

function UI:Toggle()
  local frame = self:Create()
  if frame:IsShown() then frame:Hide() else frame:Show() end
end

BG:On("SESSION_UPDATED", function() UI:Refresh() end)
BG:On("SESSION_ENDED", function() UI:Refresh() end)
BG:On("INVITES_UPDATED", function() UI:Refresh() end)
