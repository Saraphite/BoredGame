-- Pure helpers with no WoW API use, so game rules can rely on them in tests.
local _, ns = ...
local BG = ns.BG

local Util = {}
BG.Util = Util

function Util.DeepCopy(value)
  if type(value) ~= "table" then return value end
  local copy = {}
  for k, v in pairs(value) do copy[Util.DeepCopy(k)] = Util.DeepCopy(v) end
  return copy
end

function Util.IndexOf(list, value)
  for i = 1, #list do
    if list[i] == value then return i end
  end
  return nil
end

---------------------------------------------------------------------------
-- Seedable RNG (Park-Miller minimal standard). WoW's math.random cannot be
-- seeded, but shuffles must be reproducible in tests, replays and resumes.
-- Every intermediate value stays below 2^53, so doubles keep it exact.
---------------------------------------------------------------------------
local MODULUS = 2147483647
local MULTIPLIER = 16807

local RNG = {}
RNG.__index = RNG

function Util.NewRNG(seed)
  seed = math.floor(tonumber(seed) or 1) % MODULUS
  if seed <= 0 then seed = seed + MODULUS - 1 end
  return setmetatable({ seed = seed }, RNG)
end

-- Rebuild an RNG from a saved or received seed table.
function Util.RestoreRNG(saved)
  return Util.NewRNG(saved and saved.seed or 1)
end

-- Integer in [lo, hi], or [1, lo] when called with one argument.
function RNG:Next(lo, hi)
  self.seed = (self.seed * MULTIPLIER) % MODULUS
  if not lo then return self.seed / MODULUS end
  if not hi then lo, hi = 1, lo end
  return lo + (self.seed % (hi - lo + 1))
end

function RNG:Shuffle(list)
  for i = #list, 2, -1 do
    local j = self:Next(1, i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

function Util.RandomSeed()
  return math.random(1, MODULUS - 1)
end
