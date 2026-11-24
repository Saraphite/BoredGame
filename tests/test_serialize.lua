local H = ...
local ns = H.LoadPure({ "Core/Util.lua", "Core/Serialize.lua" })
local S = ns.BG.Serialize

local function deepEqual(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not deepEqual(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

local function roundTrip(value)
  local encoded = S.Encode(value)
  local ok, decoded = S.Decode(encoded)
  H.ok(ok, "decode failed: " .. tostring(decoded) .. " for " .. encoded)
  H.ok(deepEqual(value, decoded), "round trip changed the value: " .. encoded)
  return encoded
end

return {
  { "round-trips plain values", function()
    roundTrip("hello")
    roundTrip("")
    roundTrip(true)
    roundTrip(false)
    for _, n in ipairs({ 0, 1, -5, 3.25, 0.1, 1e20, 2 ^ 40, -2 ^ 52, 1 / 3 }) do roundTrip(n) end
  end },

  { "round-trips nested tables and arrays", function()
    roundTrip({})
    roundTrip({ 1, 2, 3 })
    roundTrip({ a = 1, b = { c = "d", e = { true, false } } })
    roundTrip({ [1] = "x", [3] = "y" }) -- sparse, so not an array
    roundTrip({ 10, 20, name = "mixed" })
    roundTrip({ cells = { 0, 0, 1, 2, 0 }, line = { { 1, 4 }, { 2, 4 } } })
  end },

  { "escapes every awkward byte", function()
    local bytes = {}
    for b = 0, 255 do bytes[#bytes + 1] = string.char(b) end
    local all = table.concat(bytes)
    local encoded = roundTrip({ text = all, ["key;with~odd|chars"] = all })
    H.ok(not encoded:find("[%c|]"), "control characters or '|' leaked into the output")
  end },

  { "rejects malformed input without throwing", function()
    for _, bad in ipairs({ "", "Sabc", "N12", "Nabc;", "{S1;", "[N1;", "X", "N1;N2;", "{ZN1;}" }) do
      local ok = S.Decode(bad)
      H.eq(ok, false, "decoding " .. string.format("%q", bad))
    end
    H.eq((S.Decode(nil)), false, "decoding nil")
  end },

  { "refuses unserializable values", function()
    H.ok(not pcall(S.Encode, { f = function() end }), "functions should fail")
    H.ok(not pcall(S.Encode, 0 / 0), "NaN should fail")
  end },

  { "seeded RNG is reproducible", function()
    local a, b = ns.BG.Util.NewRNG(42), ns.BG.Util.NewRNG(42)
    for _ = 1, 100 do H.eq(a:Next(1, 6), b:Next(1, 6), "same seed, same rolls") end
    local deck = {}
    for i = 1, 52 do deck[i] = i end
    ns.BG.Util.NewRNG(7):Shuffle(deck)
    local seen = {}
    for _, card in ipairs(deck) do seen[card] = true end
    for i = 1, 52 do H.ok(seen[i], "shuffle lost card " .. i) end
  end },
}
