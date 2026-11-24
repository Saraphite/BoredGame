-- Popup shown when someone in the group opens a table.
local _, ns = ...
local BG = ns.BG

local POPUP = "BOARDGAMES_INVITE"
local shownSid

StaticPopupDialogs[POPUP] = {
  text = "%s wants to play %s.",
  button1 = "Join",
  button2 = "Not now",
  OnAccept = function(_, sid)
    local ok, why = BG.Session:Join(sid)
    if ok then
      BG.UI:Show()
    else
      BG:Print("Can't join: " .. tostring(why))
    end
  end,
  OnHide = function() shownSid = nil end,
  timeout = 60,
  whileDead = true,
  hideOnEscape = true,
  preferredIndex = 3,
}

BG:On("INVITE_RECEIVED", function(invite)
  if BG.Session:IsActive() then return end
  local game = BG:GetGame(invite.g)
  local host = BG.ShortName(invite.host)
  local ok, why = BG.Session:CheckCompatible(invite)
  if not ok then
    BG:Print(host .. " opened a table for " .. (game and game.name or invite.g) .. ", but " .. why .. ".")
    return
  end
  if StaticPopup_Show(POPUP, host, game.name, invite.sid) then
    shownSid = invite.sid
    if SOUNDKIT and SOUNDKIT.READY_CHECK then PlaySound(SOUNDKIT.READY_CHECK) end
  end
end)

-- Hide the popup if that table closes or fills up before we answer.
BG:On("INVITES_UPDATED", function(invites)
  if shownSid and not invites[shownSid] then
    StaticPopup_Hide(POPUP)
  end
end)
