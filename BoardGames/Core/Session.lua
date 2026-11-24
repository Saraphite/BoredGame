-- Game sessions, shared and player (non-host) side. Host logic lives in
-- SessionHost.lua.
--
-- The host is the only source of truth. Players send move requests; the host
-- checks them against the game's rules, applies them and sends every player
-- a fresh snapshot of what they are allowed to see. Players never apply
-- moves themselves, so they cannot drift out of sync.
--
-- Messages (field t):
--   LOB   host -> group   open table / lobby update (doubles as the invite)
--   CLS   host -> group   table no longer open to new players
--   CAN   host -> group   game cancelled or closed
--   JOIN  player -> host  take a seat
--   DENY  host -> player  seat refused
--   ST    host -> all     state snapshot (whispered per seat if hidden)
--   MV    player -> host  move request
--   REJ   host -> player  move refused
--   RES   player -> host  resign
--   LV    player -> host  leaving
--   SYNC  anyone -> group "I just logged in, resend anything I'm part of"
local _, ns = ...
local BG = ns.BG
local Net, Util = BG.Net, BG.Util

local Session = {}
BG.Session = Session

Session.current = nil -- the one session this client is seated in
Session.invites = {}  -- sid -> open table we could join
Session.closed = {}   -- sid -> true for tables we've left; ignore their messages

local function me()
  return BG.PlayerName()
end

function Session:IsActive()
  local s = self.current
  return s ~= nil and (s.status == "lobby" or s.status == "playing")
end

function Session:Update(reason)
  BG:Fire("SESSION_UPDATED", self.current, reason)
end

-- Local teardown only; callers send any messages first.
function Session:End(why)
  local s = self.current
  if not s then return end
  self.current = nil
  self.closed[s.sid] = true
  if s.isHost and BG.db then BG.db.hosted = nil end
  BG:Fire("SESSION_ENDED", s, why)
end

function Session:CheckCompatible(info)
  if info.p ~= nil and info.p ~= BG.PROTOCOL then
    return false, "they have a different Board Games version"
  end
  local game = BG:GetGame(info.g)
  if not game then return false, "you don't have this game installed" end
  if game.version ~= info.gv then return false, game.name .. " versions differ" end
  return true
end

local function newSession(host, info)
  return {
    sid = info.sid,
    host = host,
    isHost = false,
    gameId = info.g,
    gameVersion = info.gv,
    options = info.o or {},
    min = info.min,
    max = info.max,
    seats = info.seats or {},
    status = info.st or "lobby",
    seq = 0,
  }
end

---------------------------------------------------------------------------
-- Snapshots (the host applies its own through this too)
---------------------------------------------------------------------------
function Session:ApplySnapshot(s, msg)
  s.seq = msg.seq
  s.round = msg.rd
  s.status = msg.st
  s.seats = msg.seats or {}
  s.view = msg.v
  s.active = msg.a or {}
  s.result = msg.r
  s.last = msg.l
  s.mySeat = Util.IndexOf(s.seats, me())
  if s.status == "finished" then self:RecordResult(s) end
  self:Update("state")
end

function Session:RecordResult(s)
  local db = BG.db
  if not db or not s.result or not s.mySeat then return end
  local key = s.sid .. "#" .. tostring(s.round)
  if db.lastResult == key then return end -- already counted (e.g. resync)
  db.lastResult = key
  local stats = db.stats[s.gameId] or { w = 0, l = 0, d = 0 }
  db.stats[s.gameId] = stats
  local winners = s.result.winners or {}
  if #winners == 0 then
    stats.d = stats.d + 1
  elseif Util.IndexOf(winners, s.mySeat) then
    stats.w = stats.w + 1
  else
    stats.l = stats.l + 1
  end
end

---------------------------------------------------------------------------
-- Player actions
---------------------------------------------------------------------------
function Session:Join(sid)
  local invite = self.invites[sid]
  if not invite then return false, "that invite has expired" end
  if self:IsActive() then return false, "you're already in a game" end
  local ok, why = self:CheckCompatible(invite)
  if not ok then return false, why end
  self.current = newSession(invite.host, invite)
  self.invites[sid] = nil
  Net:Whisper(invite.host, { t = "JOIN", sid = sid })
  BG:Fire("INVITES_UPDATED", self.invites)
  self:Update("joining")
  return true
end

function Session:Decline(sid)
  self.invites[sid] = nil
  BG:Fire("INVITES_UPDATED", self.invites)
end

function Session:SubmitMove(move)
  local s = self.current
  if not s or s.status ~= "playing" or not s.mySeat then return end
  if s.isHost then
    self:HostHandleMove(s.mySeat, move)
  else
    Net:Whisper(s.host, { t = "MV", sid = s.sid, seq = s.seq, m = move })
  end
end

function Session:Resign()
  local s = self.current
  if not s or s.status ~= "playing" or not s.mySeat then return end
  if s.isHost then
    self:HostHandleResign(s.mySeat)
  else
    Net:Whisper(s.host, { t = "RES", sid = s.sid })
  end
end

-- Leave the table. For the host this closes it for everyone.
function Session:Leave(why)
  local s = self.current
  if not s then return end
  if s.isHost then
    self:HostCancel(why)
    return
  end
  -- Also sent after a finished game, so the host won't offer a rematch.
  Net:Whisper(s.host, { t = "LV", sid = s.sid })
  self:End(why)
end

---------------------------------------------------------------------------
-- Messages from hosts
---------------------------------------------------------------------------
Net:On("LOB", function(sender, msg)
  local s = Session.current
  local seated = Util.IndexOf(msg.seats or {}, me())
  if s and s.sid == msg.sid then
    if sender ~= s.host then return end
    s.seats = msg.seats or {}
    s.mySeat = seated
    Session:Update("lobby")
    return
  end
  if seated and not Session:IsActive() and not Session.closed[msg.sid] then
    -- We're seated but don't know the table: we reloaded while in a lobby.
    Session.current = newSession(sender, msg)
    Session.current.mySeat = seated
    Session:Update("lobby")
    return
  end
  local isNew = Session.invites[msg.sid] == nil
  if msg.st == "lobby" and #(msg.seats or {}) < (msg.max or 0) then
    msg.host = sender
    Session.invites[msg.sid] = msg
    if isNew then BG:Fire("INVITE_RECEIVED", msg) end
  else
    Session.invites[msg.sid] = nil
  end
  BG:Fire("INVITES_UPDATED", Session.invites)
end)

Net:On("CLS", function(sender, msg)
  local invite = Session.invites[msg.sid]
  if invite and invite.host == sender then
    Session.invites[msg.sid] = nil
    BG:Fire("INVITES_UPDATED", Session.invites)
  end
end)

Net:On("CAN", function(sender, msg)
  local invite = Session.invites[msg.sid]
  if invite and invite.host == sender then
    Session.invites[msg.sid] = nil
    BG:Fire("INVITES_UPDATED", Session.invites)
  end
  local s = Session.current
  if s and s.sid == msg.sid and s.host == sender then
    if s.status ~= "finished" then
      BG:Print(BG.ShortName(sender) .. " closed the game" .. (msg.why and (": " .. msg.why) or "."))
    end
    Session:End(msg.why)
  end
end)

Net:On("DENY", function(sender, msg)
  local s = Session.current
  if s and s.sid == msg.sid and s.host == sender then
    BG:Print("Couldn't join: " .. tostring(msg.why))
    Session:End(msg.why)
  end
end)

Net:On("REJ", function(sender, msg)
  local s = Session.current
  if s and s.sid == msg.sid and s.host == sender then
    BG:Fire("MOVE_REJECTED", s, msg.why)
  end
end)

Net:On("ST", function(sender, msg)
  if Session.closed[msg.sid] then return end
  if not Util.IndexOf(msg.seats or {}, me()) then return end -- spectating: not yet
  local s = Session.current
  if s and s.sid ~= msg.sid then
    if Session:IsActive() then return end -- busy at another table
    s = nil
  end
  if not s then
    if not Session:CheckCompatible(msg) then return end
    s = newSession(sender, msg)
    Session.current = s
  end
  if sender ~= s.host or s.isHost then return end
  if (msg.seq or 0) <= (s.seq or 0) then return end -- stale or duplicate
  Session:ApplySnapshot(s, msg)
end)

---------------------------------------------------------------------------
-- Group changes and logging in
---------------------------------------------------------------------------
local rosterCheckPending = false

function Session:CheckRoster()
  local members = BG.GroupMembers()
  if not members then return end -- names hidden right now; check later
  local changed = false
  for sid, invite in pairs(self.invites) do
    if not members[invite.host] then
      self.invites[sid] = nil
      changed = true
    end
  end
  if changed then BG:Fire("INVITES_UPDATED", self.invites) end
  local s = self.current
  if not s then return end
  if s.isHost then
    self:HostCheckRoster(members)
  elseif not members[s.host] then
    if s.status ~= "finished" then BG:Print(BG.ShortName(s.host) .. " left the group.") end
    self:End("host left the group")
  end
end

BG:RegisterEvent("GROUP_ROSTER_UPDATE", function()
  if rosterCheckPending then return end
  rosterCheckPending = true
  -- The roster settles over a moment; check once it has.
  BG.After(1, function()
    rosterCheckPending = false
    Session:CheckRoster()
  end)
end)

BG:On("LOGIN", function()
  BG.After(5, function()
    if not Session.current and BG.GroupChannel() then
      Net:Broadcast({ t = "SYNC" })
    end
  end)
end)
