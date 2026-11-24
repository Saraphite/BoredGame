-- Compact, addon-message-safe serialization of plain Lua values.
--
--   T / F          booleans          Z        nil (array holes are not allowed)
--   N<number>;     numbers           S<str>;  strings, with ~XX hex escapes
--   [ v v ... ]    arrays 1..n       { k v k v ... }  other tables
--
-- Control bytes, '~', ';' and '|' are escaped, so output is safe to send.
local _, ns = ...
local BG = ns.BG

local Serialize = {}
BG.Serialize = Serialize

local MAX_DEPTH = 32

local function escapeChar(c)
  return string.format("~%02X", c:byte())
end

local function unescapeHex(hex)
  return string.char(tonumber(hex, 16))
end

local function isArray(t)
  local n = #t
  if n == 0 then return false end
  for i = 1, n do
    if t[i] == nil then return false end
  end
  local count = 0
  for _ in pairs(t) do count = count + 1 end
  return count == n
end

local function encodeValue(v, out, depth)
  local kind = type(v)
  if kind == "string" then
    out[#out + 1] = "S" .. (v:gsub("[%c~;|]", escapeChar)) .. ";"
  elseif kind == "number" then
    if v ~= v or v == math.huge or v == -math.huge then
      error("cannot serialize NaN or infinity")
    end
    -- %.17g round-trips every double and prints integers without a
    -- decimal point. (%d would overflow on builds with a 32-bit long.)
    out[#out + 1] = string.format("N%.17g;", v)
  elseif kind == "boolean" then
    out[#out + 1] = v and "T" or "F"
  elseif kind == "nil" then
    out[#out + 1] = "Z"
  elseif kind == "table" then
    if depth >= MAX_DEPTH then error("table nested too deeply") end
    if isArray(v) then
      out[#out + 1] = "["
      for i = 1, #v do encodeValue(v[i], out, depth + 1) end
      out[#out + 1] = "]"
    else
      out[#out + 1] = "{"
      for k, val in pairs(v) do
        encodeValue(k, out, depth + 1)
        encodeValue(val, out, depth + 1)
      end
      out[#out + 1] = "}"
    end
  else
    error("cannot serialize a " .. kind)
  end
end

function Serialize.Encode(value)
  local out = {}
  encodeValue(value, out, 0)
  return table.concat(out)
end

local function decodeValue(s, pos, depth)
  local tag = s:sub(pos, pos)
  if tag == "S" or tag == "N" then
    local finish = s:find(";", pos + 1, true)
    if not finish then error("unterminated value at " .. pos) end
    local body = s:sub(pos + 1, finish - 1)
    if tag == "S" then
      return (body:gsub("~(%x%x)", unescapeHex)), finish + 1
    end
    local n = tonumber(body)
    if not n then error("bad number at " .. pos) end
    return n, finish + 1
  elseif tag == "T" then
    return true, pos + 1
  elseif tag == "F" then
    return false, pos + 1
  elseif tag == "Z" then
    return nil, pos + 1
  elseif tag == "[" or tag == "{" then
    if depth >= MAX_DEPTH then error("table nested too deeply") end
    local close = (tag == "[") and "]" or "}"
    local t, n = {}, 0
    pos = pos + 1
    while true do
      if pos > #s then error("unterminated table") end
      if s:sub(pos, pos) == close then return t, pos + 1 end
      local key, value
      if tag == "[" then
        value, pos = decodeValue(s, pos, depth + 1)
        n = n + 1
        key = n
      else
        key, pos = decodeValue(s, pos, depth + 1)
        if key == nil then error("nil table key") end
        value, pos = decodeValue(s, pos, depth + 1)
      end
      t[key] = value
    end
  end
  error("unexpected '" .. tag .. "' at " .. pos)
end

-- Returns ok, value. Never throws on malformed input.
function Serialize.Decode(s)
  if type(s) ~= "string" or s == "" then return false, "empty input" end
  local ok, value, nextPos = pcall(decodeValue, s, 1, 0)
  if not ok then return false, value end
  if nextPos ~= #s + 1 then return false, "trailing data" end
  return true, value
end
