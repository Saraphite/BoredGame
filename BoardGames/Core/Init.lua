-- BoardGames: core namespace, internal callbacks, events, identity helpers
-- and slash commands. Every other file hangs off the BG table created here.
local ADDON_NAME, ns = ...

local BG = {}
ns.BG = BG
_G.BoardGames = BG

BG.ADDON_NAME = ADDON_NAME
BG.VERSION = "0.1.0"
BG.PROTOCOL = 1 -- bump when the wire format changes incompatibly

---------------------------------------------------------------------------
-- Output
---------------------------------------------------------------------------
function BG:Print(msg)
  local frame = DEFAULT_CHAT_FRAME
  if frame then
    frame:AddMessage("|cff33ff99Board Games|r: " .. tostring(msg))
  else
    print("Board Games: " .. tostring(msg))
  end
end

function BG:Debug(...)
  if not (BG.db and BG.db.debug) then return end
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  BG:Print("|cff999999" .. table.concat(parts, " ") .. "|r")
end

local function reportError(err)
  local handler = geterrorhandler and geterrorhandler()
  if handler then handler(err) else print(err) end
end

---------------------------------------------------------------------------
-- Internal callbacks: modules and UI talk to each other through these.
---------------------------------------------------------------------------
local callbacks = {}

function BG:On(event, fn)
  local list = callbacks[event]
  if not list then
    list = {}
    callbacks[event] = list
  end
  list[#list + 1] = fn
end

function BG:Fire(event, ...)
  local list = callbacks[event]
  if not list then return end
  for i = 1, #list do
    local ok, err = pcall(list[i], ...)
    if not ok then reportError(err) end
  end
end

---------------------------------------------------------------------------
-- WoW events
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local eventHandlers = {}
BG.eventFrame = eventFrame

function BG:RegisterEvent(event, fn)
  local list = eventHandlers[event]
  if not list then
    list = {}
    eventHandlers[event] = list
    eventFrame:RegisterEvent(event)
  end
  list[#list + 1] = fn
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = eventHandlers[event]
  if not list then return end
  for i = 1, #list do
    local ok, err = pcall(list[i], ...)
    if not ok then reportError(err) end
  end
end)

function BG.After(seconds, fn)
  C_Timer.After(seconds, fn)
end

---------------------------------------------------------------------------
-- Identity: every player is tracked by their full "Name-Realm".
---------------------------------------------------------------------------
function BG.NormalizeName(name)
  if not name or name == "" then return nil end
  if name:find("-", 1, true) then return name end
  local realm = GetNormalizedRealmName and GetNormalizedRealmName()
  if realm and realm ~= "" then return name .. "-" .. realm end
  return name
end

function BG.PlayerName()
  if BG.playerName then return BG.playerName end
  local name = BG.NormalizeName(UnitName("player"))
  -- Only cache once the realm is known (it can be missing very early).
  if name and name:find("-", 1, true) then BG.playerName = name end
  return name
end

function BG.ShortName(fullName)
  if not fullName then return "?" end
  return fullName:match("^([^-]+)") or fullName
end

-- The addon-message channel that reaches the whole group, or nil.
function BG.GroupChannel()
  if IsInRaid() then return "RAID" end
  if IsInGroup() then return "PARTY" end
  return nil
end

-- Set of full names in the group, always including the player. Returns nil
-- if the client is hiding names as "secret values" (Midnight-era clients,
-- e.g. in instanced combat): callers must then skip membership checks.
function BG.GroupMembers()
  local isSecret = issecretvalue
  local members = {}
  members[BG.PlayerName()] = true
  local unitPrefix, count
  if IsInRaid() then
    unitPrefix, count = "raid", GetNumGroupMembers()
  elseif IsInGroup() then
    unitPrefix, count = "party", GetNumSubgroupMembers()
  else
    return members
  end
  for i = 1, count do
    local name, realm = UnitName(unitPrefix .. i)
    if isSecret and (isSecret(name) or isSecret(realm)) then return nil end
    if name and name ~= UNKNOWNOBJECT then
      -- UnitName gives "Pyrewood Village"; message senders use the
      -- normalized "PyrewoodVillage".
      if realm and realm ~= "" then name = name .. "-" .. realm:gsub("[%s%-]", "") end
      members[BG.NormalizeName(name)] = true
    end
  end
  return members
end

---------------------------------------------------------------------------
-- Saved variables and login
---------------------------------------------------------------------------
BG:RegisterEvent("ADDON_LOADED", function(name)
  if name ~= ADDON_NAME then return end
  BoardGamesDB = BoardGamesDB or {}
  local db = BoardGamesDB
  db.dbVersion = db.dbVersion or 1
  db.stats = db.stats or {}
  db.ui = db.ui or {}
  BG.db = db
  BG:Fire("DB_READY", db)
end)

BG:RegisterEvent("PLAYER_LOGIN", function()
  BG.playerName = nil
  BG:Fire("LOGIN")
end)

---------------------------------------------------------------------------
-- Slash commands. (/bg is taken by battleground chat in Classic.)
---------------------------------------------------------------------------
SLASH_BOARDGAMES1 = "/boardgames"
SLASH_BOARDGAMES2 = "/bgames"

SlashCmdList.BOARDGAMES = function(msg)
  local cmd = (msg or ""):lower():match("^%s*(%S*)")
  if cmd == "" then
    if BG.UI then BG.UI:Toggle() end
  elseif cmd == "version" then
    BG:Print("version " .. BG.VERSION .. ", protocol " .. BG.PROTOCOL)
  elseif cmd == "debug" then
    BG.db.debug = not BG.db.debug
    BG:Print("debug " .. (BG.db.debug and "on" or "off"))
  elseif cmd == "leave" then
    if BG.Session then BG.Session:Leave("left the game") end
  else
    BG:Print("/bgames - open the window")
    BG:Print("/bgames leave - leave the current game")
    BG:Print("/bgames version | debug")
  end
end
