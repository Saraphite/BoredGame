-- Addon-message transport: serializes tables, splits anything over the
-- 255-byte limit into chunks, throttles sends and dispatches by message type.
-- Uses ChatThrottleLib when another addon has loaded it, and holds messages
-- while the client blocks addon messaging.
local _, ns = ...
local BG = ns.BG
local Serialize = BG.Serialize

local Net = {}
BG.Net = Net

Net.PREFIX = "BoardGames"
local MAX_TEXT = 255
local CHUNK_SIZE = 240
local BUCKET_SIZE = 8       -- messages we may send in a burst
local REFILL_PER_SEC = 1    -- sustained rate once the burst is used
local REASSEMBLY_TIMEOUT = 60

C_ChatInfo.RegisterAddonMessagePrefix(Net.PREFIX)

local handlers = {}
local partials = {}
local nextId = 0

function Net:On(msgType, fn)
  handlers[msgType] = fn
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local queue = {}
local tokens = BUCKET_SIZE
local queueFrame = CreateFrame("Frame")
queueFrame:Hide()

local SendResult = Enum and Enum.SendAddonMessageResult
local function isThrottled(result)
  if not SendResult or type(result) ~= "number" then return false end
  return result == SendResult.AddonMessageThrottle
      or result == SendResult.ChannelThrottle
end

-- Midnight-era clients (which Forever runs on) can block addon messages,
-- e.g. during instanced combat. Hold the queue until that lifts rather than
-- losing moves. Older clients don't have this function.
local function inLockdown()
  local check = C_ChatInfo.InChatMessagingLockdown
  return check and check() or false
end

local function processQueue()
  if inLockdown() then
    queueFrame:Show() -- OnUpdate keeps checking
    return
  end
  local ctl = ChatThrottleLib
  while #queue > 0 do
    local item = queue[1]
    if ctl and ctl.SendAddonMessage then
      -- Another addon loaded ChatThrottleLib; let it share the bandwidth.
      ctl:SendAddonMessage("NORMAL", Net.PREFIX, item.text, item.chatType, item.target, Net.PREFIX)
    else
      if tokens < 1 then break end
      local result = C_ChatInfo.SendAddonMessage(Net.PREFIX, item.text, item.chatType, item.target)
      if isThrottled(result) then
        tokens = 0 -- server says slow down; retry this item later
        break
      end
      if type(result) == "number" and SendResult and result ~= SendResult.Success then
        BG:Debug("send failed, result", result)
      end
      tokens = tokens - 1
    end
    table.remove(queue, 1)
  end
  if #queue > 0 then queueFrame:Show() else queueFrame:Hide() end
end

queueFrame:SetScript("OnUpdate", function(_, elapsed)
  tokens = math.min(BUCKET_SIZE, tokens + elapsed * REFILL_PER_SEC)
  processQueue()
end)

local function sendText(text, chatType, target)
  queue[#queue + 1] = { text = text, chatType = chatType, target = target }
  processQueue()
end

-- Frames: "1<payload>" for a single message, otherwise
-- "B<id>:<chunk>", "C<id>:<chunk>" ... "E<id>:<chunk>".
function Net:Send(msg, chatType, target)
  if not chatType then return false end
  local payload = Serialize.Encode(msg)
  BG:Debug("send", chatType, target or "", msg.t, #payload .. "b")
  if #payload < MAX_TEXT then
    sendText("1" .. payload, chatType, target)
    return true
  end
  nextId = (nextId + 1) % 10000
  local id = tostring(nextId)
  local pos, length = 1, #payload
  while pos <= length do
    local chunk = payload:sub(pos, pos + CHUNK_SIZE - 1)
    local tag
    if pos == 1 then tag = "B"
    elseif pos + CHUNK_SIZE > length then tag = "E"
    else tag = "C" end
    sendText(tag .. id .. ":" .. chunk, chatType, target)
    pos = pos + CHUNK_SIZE
  end
  return true
end

-- Send to everyone in the party or raid. Returns false when not grouped.
function Net:Broadcast(msg)
  return Net:Send(msg, BG.GroupChannel())
end

function Net:Whisper(target, msg)
  return Net:Send(msg, "WHISPER", target)
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function dispatch(sender, payload, channel)
  local ok, msg = Serialize.Decode(payload)
  if not ok or type(msg) ~= "table" or type(msg.t) ~= "string" then
    BG:Debug("bad message from", sender, msg)
    return
  end
  BG:Debug("recv", channel, sender, msg.t)
  local handler = handlers[msg.t]
  if handler then handler(sender, msg, channel) end
end

local function purgeStale(now)
  for key, partial in pairs(partials) do
    if now - partial.time > REASSEMBLY_TIMEOUT then partials[key] = nil end
  end
end

function Net:Receive(text, channel, sender)
  local kind = text:sub(1, 1)
  if kind == "1" then
    dispatch(sender, text:sub(2), channel)
    return
  end
  local id, chunk = text:match("^[BCE](%d+):(.*)$")
  if not id then return end
  local key = sender .. ":" .. id
  if kind == "B" then
    local now = GetTime()
    purgeStale(now)
    partials[key] = { time = now, parts = { chunk } }
    return
  end
  local partial = partials[key]
  if not partial then return end -- missed the start; drop it
  partial.parts[#partial.parts + 1] = chunk
  if kind == "E" then
    partials[key] = nil
    dispatch(sender, table.concat(partial.parts), channel)
  end
end

BG:RegisterEvent("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
  if prefix ~= Net.PREFIX then return end
  sender = BG.NormalizeName(sender)
  if not sender or sender == BG.PlayerName() then return end -- our own echo
  Net:Receive(text, channel, sender)
end)
