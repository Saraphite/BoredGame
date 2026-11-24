-- Host side of a session: lobby, rule enforcement, snapshots, persistence.
local _, ns = ...
local BG = ns.BG
local Net, Util, Session = BG.Net, BG.Util, BG.Session

local SAVE_EXPIRY = 3 * 60 * 60 -- forget a saved game after three hours
local counter = 0

local function me()
  return BG.PlayerName()
end

local function lobbyMessage(s)
  return {
    t = "LOB", sid = s.sid, st = s.status, seats = s.seats,
    g = s.gameId, gv = s.gameVersion, p = BG.PROTOCOL,
    o = s.options, min = s.min, max = s.max,
  }
end

local function stateMessage(s, game, seat)
  local view = s.state
  if game.ViewFor then view = game.ViewFor(s.state, seat) end
  return {
    t = "ST", sid = s.sid, seq = s.seq, rd = s.round, st = s.status,
    seats = s.seats, v = view,
    a = (s.status == "playing") and game.ActiveSeats(s.state) or {},
    r = s.result, l = s.last,
    g = s.gameId, gv = s.gameVersion, p = BG.PROTOCOL,
    o = s.options, min = s.min, max = s.max,
  }
end

---------------------------------------------------------------------------
-- Lobby
---------------------------------------------------------------------------
function Session:Host(gameId, options)
  if self:IsActive() then return false, "you're already in a game" end
  local game = BG:GetGame(gameId)
  if not game then return false, "unknown game" end
  if not BG.GroupChannel() then return false, "join a party first" end
  counter = counter + 1
  local s = {
    sid = string.format("%s:%d:%d", BG.ShortName(me()), time(), counter),
    host = me(),
    isHost = true,
    gameId = gameId,
    gameVersion = game.version,
    options = BG:ResolveOptions(game, options),
    min = game.seats.min,
    max = game.seats.max,
    seats = { me() },
    status = "lobby",
    seq = 0,
    round = 0,
  }
  s.mySeat = 1
  self.current = s
  Net:Broadcast(lobbyMessage(s))
  self:Update("hosting")
  return true
end

function Session:Start()
  local s = self.current
  if not s or not s.isHost or s.status ~= "lobby" then return false end
  if #s.seats < s.min then return false, "waiting for more players" end
  Net:Broadcast({ t = "CLS", sid = s.sid })
  self:HostNewGame(s)
  return true
end

function Session:HostNewGame(s)
  local game = BG:GetGame(s.gameId)
  s.rng = Util.NewRNG(Util.RandomSeed())
  s.state = game.NewState(#s.seats, s.options, s.rng)
  s.history = {}
  s.round = (s.round or 0) + 1
  s.status = "playing"
  s.result = nil
  s.last = nil
  self:Publish(s)
end

-- Play again with the same players; whoever went first now goes last.
function Session:Rematch()
  local s = self.current
  if not s or not s.isHost or s.status ~= "finished" then return false end
  local members = BG.GroupMembers()
  for _, player in ipairs(s.seats) do
    if members and not members[player] then
      return false, BG.ShortName(player) .. " has left the group"
    end
    if s.departed and s.departed[player] then
      return false, BG.ShortName(player) .. " has left the table"
    end
  end
  table.insert(s.seats, table.remove(s.seats, 1))
  self:HostNewGame(s)
  return true
end

function Session:HostCancel(why)
  local s = self.current
  if not s or not s.isHost then return end
  Net:Broadcast({ t = "CAN", sid = s.sid, why = why })
  self:End(why)
end

---------------------------------------------------------------------------
-- Snapshots
---------------------------------------------------------------------------
function Session:Publish(s)
  local game = BG:GetGame(s.gameId)
  s.seq = s.seq + 1
  if game.hidden then
    for seat, player in ipairs(s.seats) do
      local msg = stateMessage(s, game, seat)
      if player == me() then
        self:ApplySnapshot(s, Util.DeepCopy(msg))
      else
        Net:Whisper(player, msg)
      end
    end
  else
    local msg = stateMessage(s, game, nil)
    Net:Broadcast(msg)
    -- A copy, so the UI can never touch the authoritative state.
    self:ApplySnapshot(s, Util.DeepCopy(msg))
  end
  self:HostSave(s)
end

function Session:HostResend(s, player)
  local game = BG:GetGame(s.gameId)
  local seat = Util.IndexOf(s.seats, player)
  if s.status == "lobby" then
    Net:Whisper(player, lobbyMessage(s))
  elseif seat then
    Net:Whisper(player, stateMessage(s, game, seat))
  end
end

---------------------------------------------------------------------------
-- Moves
---------------------------------------------------------------------------
-- from is nil when the host itself is moving; seq is the snapshot the
-- player was looking at when they moved.
function Session:HostHandleMove(seat, move, from, seq)
  local s = self.current
  local function reject(why)
    if from then
      Net:Whisper(from, { t = "REJ", sid = s.sid, why = why })
    else
      BG:Fire("MOVE_REJECTED", s, why)
    end
  end
  if s.status ~= "playing" then return reject("the game isn't in progress") end
  if from and seq ~= s.seq then
    reject("your board was out of date")
    self:HostResend(s, from)
    return
  end
  local game = BG:GetGame(s.gameId)
  if not Util.IndexOf(game.ActiveSeats(s.state), seat) then
    return reject("it isn't your turn")
  end
  local ok, legal, why = pcall(game.IsLegalMove, s.state, seat, move)
  if not ok then
    BG:Print("Rules error in " .. game.name .. ": " .. tostring(legal))
    return reject("rules error")
  end
  if not legal then return reject(why or "that move isn't allowed") end

  -- Apply to a copy so a rules bug can't leave the real state half-changed.
  local working = Util.DeepCopy(s.state)
  local seedBefore = s.rng.seed
  local applied, events = pcall(game.ApplyMove, working, seat, move, s.rng)
  if not applied then
    s.rng.seed = seedBefore
    BG:Print("Rules error in " .. game.name .. ": " .. tostring(events))
    return reject("rules error")
  end
  s.state = working
  s.history[#s.history + 1] = { seat = seat, m = move }
  s.last = { seat = seat, m = move, e = events or {} }
  s.result = game.Result(s.state)
  if s.result then s.status = "finished" end
  self:Publish(s)
end

function Session:HostHandleResign(seat, why)
  local s = self.current
  if not s or s.status ~= "playing" then return end
  local game = BG:GetGame(s.gameId)
  local result = game.Resign and game.Resign(s.state, seat)
  if not result then
    local winners = {}
    for other = 1, #s.seats do
      if other ~= seat then winners[#winners + 1] = other end
    end
    result = { winners = winners }
  end
  result.resigned = seat
  result.why = why
  s.result = result
  s.status = "finished"
  s.last = { seat = seat, resign = true }
  self:Publish(s)
end

---------------------------------------------------------------------------
-- Messages from players
---------------------------------------------------------------------------
local function hostedSession(sid)
  local s = Session.current
  if s and s.isHost and s.sid == sid then return s end
  return nil
end

Net:On("JOIN", function(sender, msg)
  local s = hostedSession(msg.sid)
  if not s then
    Net:Whisper(sender, { t = "DENY", sid = msg.sid, why = "that table is closed" })
    return
  end
  if Util.IndexOf(s.seats, sender) then
    Session:HostResend(s, sender)
    return
  end
  local refusal
  local members = BG.GroupMembers() -- nil if names are hidden; allow then
  if s.status ~= "lobby" then
    refusal = "the game has already started"
  elseif #s.seats >= s.max then
    refusal = "the table is full"
  elseif members and not members[sender] then
    refusal = "you're not in the group"
  end
  if refusal then
    Net:Whisper(sender, { t = "DENY", sid = msg.sid, why = refusal })
    return
  end
  s.seats[#s.seats + 1] = sender
  Net:Broadcast(lobbyMessage(s))
  Session:Update("lobby")
  if #s.seats >= s.max then Session:Start() end
end)

Net:On("MV", function(sender, msg)
  local s = hostedSession(msg.sid)
  local seat = s and Util.IndexOf(s.seats, sender)
  if seat then Session:HostHandleMove(seat, msg.m, sender, msg.seq) end
end)

Net:On("RES", function(sender, msg)
  local s = hostedSession(msg.sid)
  local seat = s and Util.IndexOf(s.seats, sender)
  if seat then Session:HostHandleResign(seat) end
end)

local function playerLeft(s, player, why)
  local seat = Util.IndexOf(s.seats, player)
  if not seat then return end
  if s.status == "lobby" then
    table.remove(s.seats, seat)
    Net:Broadcast(lobbyMessage(s))
    Session:Update("lobby")
  elseif s.status == "playing" then
    BG:Print(BG.ShortName(player) .. " " .. why .. ".")
    s.departed = s.departed or {}
    s.departed[player] = true
    Session:HostHandleResign(seat, why)
  else
    s.departed = s.departed or {}
    s.departed[player] = true
    Session:Update("left")
  end
end

Net:On("LV", function(sender, msg)
  local s = hostedSession(msg.sid)
  if s then playerLeft(s, sender, "left the game") end
end)

Net:On("SYNC", function(sender)
  local s = Session.current
  if s and s.isHost then Session:HostResend(s, sender) end
end)

function Session:HostCheckRoster(members)
  local s = self.current
  if not BG.GroupChannel() then
    self:End("you left the group")
    return
  end
  for i = #s.seats, 1, -1 do
    local player = s.seats[i]
    if player ~= me() and not members[player] then
      playerLeft(s, player, "left the group")
    end
  end
end

---------------------------------------------------------------------------
-- Persistence: the host's game survives /reload and relogging.
---------------------------------------------------------------------------
function Session:HostSave(s)
  if not BG.db then return end
  BG.db.hosted = {
    sid = s.sid, gameId = s.gameId, gameVersion = s.gameVersion,
    options = s.options, min = s.min, max = s.max, seats = s.seats,
    status = s.status, seq = s.seq, round = s.round, state = s.state,
    rng = { seed = s.rng.seed }, history = s.history,
    result = s.result, last = s.last, savedAt = time(),
  }
end

function Session:HostRestore()
  local saved = BG.db and BG.db.hosted
  if not saved then return false end
  local game = BG:GetGame(saved.gameId)
  local fresh = time() - (saved.savedAt or 0) < SAVE_EXPIRY
  if not (game and fresh and game.version == saved.gameVersion
      and (saved.status == "playing" or saved.status == "finished")) then
    BG.db.hosted = nil
    return false
  end
  local s = Util.DeepCopy(saved)
  s.host = me()
  s.isHost = true
  s.rng = Util.RestoreRNG(saved.rng)
  self.current = s
  -- Show our own board now, then tell the others once the group is loaded.
  self:ApplySnapshot(s, Util.DeepCopy(stateMessage(s, game, Util.IndexOf(s.seats, me()))))
  BG.After(5, function()
    if self.current == s then self:Publish(s) end
  end)
  return true
end

BG:On("LOGIN", function()
  Session:HostRestore()
end)
