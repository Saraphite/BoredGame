-- Test harness: loads the real addon files into simulated WoW clients that
-- share a fake party, a message bus, a clock and timers. Works on Lua 5.1
-- (WoW's version) and 5.2+.
local H = {}
local unpack = unpack or table.unpack

-- Stand-in for a Midnight "secret value": any use other than issecretvalue
-- (concatenating, comparing as a name) makes a test fail loudly.
H.SECRET = setmetatable({}, {
  __concat = function() error("used a secret value", 2) end,
  __eq = function() error("compared a secret value", 2) end,
})

-- run.lua points these at the repo before loading anything.
H.ROOT = "."
H.ADDON = "./BoardGames/"

-- Core files in .toc order. UI files need real frames, so they're only
-- syntax-checked; games register with a stub view instead.
H.CORE_FILES = {
  "Core/Init.lua", "Core/Util.lua", "Core/Serialize.lua", "Core/Net.lua",
  "Core/Registry.lua", "Core/Session.lua", "Core/SessionHost.lua",
}

local function compile(path, env)
  local f = assert(io.open(path, "rb"), "cannot open " .. path)
  local source = f:read("*a")
  f:close()
  local chunk, err
  if setfenv then
    chunk, err = loadstring(source, "@" .. path)
    if chunk and env then setfenv(chunk, env) end
  else
    chunk, err = load(source, "@" .. path, "t", env or _G)
  end
  if not chunk then error(err, 0) end
  return chunk
end
H.compile = compile

-- Load pure files (no WoW API) into a fresh namespace, for unit tests.
function H.LoadPure(files)
  local ns = { BG = {} }
  for _, file in ipairs(files) do compile(H.ADDON .. file)("BoardGames", ns) end
  return ns
end

function H.DeepCopy(v)
  if type(v) ~= "table" then return v end
  local c = {}
  for k, val in pairs(v) do c[H.DeepCopy(k)] = H.DeepCopy(val) end
  return c
end

---------------------------------------------------------------------------
-- World: clock, timers, party and message bus shared by all clients
---------------------------------------------------------------------------
local World = {}
World.__index = World

function H.NewWorld()
  return setmetatable({ time = 100, timers = {}, bus = {}, clients = {}, group = {} }, World)
end

function World:ClientByName(full)
  for _, c in ipairs(self.clients) do
    if c.full == full then return c end
  end
end

function World:GroupMembersOf(client)
  local list = {}
  if not self.group[client.full] then return list end
  for _, c in ipairs(self.clients) do
    if self.group[c.full] then list[#list + 1] = c end
  end
  return list
end

function World:SetGroup(clients)
  self.group = {}
  for _, c in ipairs(clients) do self.group[c.full] = true end
  for _, c in ipairs(self.clients) do c:FireEvent("GROUP_ROSTER_UPDATE") end
end

function World:Send(from, prefix, text, chatType, target)
  if #text > 255 then error("addon message over 255 bytes: " .. #text, 2) end
  if text:find("\0", 1, true) then error("addon message contains a NUL byte", 2) end
  if chatType == "WHISPER" then
    local to = self:ClientByName(target)
    if to then self.bus[#self.bus + 1] = { to = to, args = { prefix, text, chatType, from.full } } end
  elseif chatType == "PARTY" or chatType == "RAID" then
    if not self.group[from.full] then return 5 end -- NotInGroup
    for _, to in ipairs(self:GroupMembersOf(from)) do
      self.bus[#self.bus + 1] = { to = to, args = { prefix, text, chatType, from.full } }
    end
  end
  self.sent = (self.sent or 0) + 1
  return 0
end

-- Deliver queued messages, run timers and OnUpdate scripts for `seconds`.
function World:Run(seconds)
  local stop = self.time + (seconds or 0)
  local step = 0.05
  repeat
    local guard = 0
    while #self.bus > 0 do
      guard = guard + 1
      if guard > 10000 then error("message storm") end
      local item = table.remove(self.bus, 1)
      if item.to.alive then item.to:FireEvent("CHAT_MSG_ADDON", unpack(item.args)) end
    end
    if self.time >= stop then break end
    self.time = self.time + step
    for i = #self.timers, 1, -1 do
      local timer = self.timers[i]
      if timer.at <= self.time then
        table.remove(self.timers, i)
        if timer.client.alive then timer.fn() end
      end
    end
    for _, c in ipairs(self.clients) do c:Tick(step) end
  until false
end

---------------------------------------------------------------------------
-- Client: one simulated WoW install with its own globals
---------------------------------------------------------------------------
local Client = {}
Client.__index = Client

local function newFrame(client)
  local f = { scripts = {}, events = {}, shown = true }
  function f:RegisterEvent(e) self.events[e] = true end
  function f:SetScript(k, fn) self.scripts[k] = fn end
  function f:Show() self.shown = true end
  function f:Hide() self.shown = false end
  function f:IsShown() return self.shown end
  client.frames[#client.frames + 1] = f
  return f
end

function H.NewClient(world, name, realm, savedDB)
  realm = realm or "Test"
  local client = setmetatable({
    world = world, name = name, full = name .. "-" .. realm, frames = {},
    chat = {}, fired = {}, alive = true,
  }, Client)
  local env = setmetatable({}, { __index = _G })
  env._G = env
  env.unpack = unpack or table.unpack
  env.UNKNOWNOBJECT = "Unknown"
  env.BoardGamesDB = savedDB
  env.SlashCmdList = {}
  env.UnitName = function(unit)
    if unit == "player" then return name end
    if client.secretNames then return H.SECRET end -- Midnight "secret value"
    local i = tonumber(unit:match("^party(%d)$"))
    local others = {}
    for _, c in ipairs(world:GroupMembersOf(client)) do
      if c ~= client then others[#others + 1] = c end
    end
    local c = i and others[i]
    if not c then return nil end
    return c.name, (c.full:match("%-(.+)$") ~= realm) and c.full:match("%-(.+)$") or nil
  end
  env.GetNormalizedRealmName = function() return realm end
  env.IsInGroup = function() return world.group[client.full] == true end
  env.IsInRaid = function() return false end
  env.GetNumSubgroupMembers = function() return math.max(0, #world:GroupMembersOf(client) - 1) end
  env.GetNumGroupMembers = function() return #world:GroupMembersOf(client) end
  env.GetTime = function() return world.time end
  env.time = function() return 1700000000 + math.floor(world.time) end
  env.C_Timer = {
    After = function(seconds, fn)
      world.timers[#world.timers + 1] = { at = world.time + seconds, fn = fn, client = client }
    end,
  }
  env.issecretvalue = function(v) return v == H.SECRET end
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    InChatMessagingLockdown = function() return client.lockdown == true end,
    SendAddonMessage = function(prefix, text, chatType, target)
      return world:Send(client, prefix, text, chatType, target)
    end,
  }
  env.Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3, ChannelThrottle = 8 } }
  env.CreateFrame = function() return newFrame(client) end
  env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) client.chat[#client.chat + 1] = msg end }
  env.geterrorhandler = function() return function(err) error(err, 0) end end
  client.env = env
  world.clients[#world.clients + 1] = client

  local ns = {}
  for _, file in ipairs(H.CORE_FILES) do compile(H.ADDON .. file, env)("BoardGames", ns) end
  compile(H.ADDON .. "Games/Connect4/Rules.lua", env)("BoardGames", ns)
  ns.Connect4.CreateView = function() return { Render = function() end } end
  ns.BG:RegisterGame(ns.Connect4)
  client.ns, client.BG = ns, ns.BG

  -- Record internal callbacks so tests can assert on them.
  for _, event in ipairs({ "INVITE_RECEIVED", "MOVE_REJECTED", "SESSION_ENDED" }) do
    ns.BG:On(event, function(...)
      client.fired[event] = (client.fired[event] or 0) + 1
      client.fired[event .. ":args"] = { ... }
    end)
  end

  client:FireEvent("ADDON_LOADED", "BoardGames")
  client:FireEvent("PLAYER_LOGIN")
  return client
end

function Client:FireEvent(event, ...)
  for _, f in ipairs(self.frames) do
    if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
  end
end

function Client:Tick(dt)
  if not self.alive then return end
  for _, f in ipairs(self.frames) do
    if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, dt) end
  end
end

-- Simulate /reload: this client stops, a fresh one loads with its saved DB.
function Client:Reload()
  self.alive = false
  for i, c in ipairs(self.world.clients) do
    if c == self then table.remove(self.world.clients, i) break end
  end
  local saved = H.DeepCopy(self.env.BoardGamesDB)
  local realm = self.full:match("%-(.+)$")
  return H.NewClient(self.world, self.name, realm, saved)
end

function Client:Session()
  return self.BG.Session.current
end

---------------------------------------------------------------------------
-- Assertions
---------------------------------------------------------------------------
local function show(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end

function H.eq(actual, expected, label)
  if actual ~= expected then
    error((label or "value") .. ": expected " .. show(expected) .. ", got " .. show(actual), 2)
  end
end

function H.ok(cond, label)
  if not cond then error(label or "assertion failed", 2) end
end

return H
