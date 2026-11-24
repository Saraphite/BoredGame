-- Game registry: every game module calls BoardGames:RegisterGame(def).
--
-- Rules functions are plain Lua and must not call the WoW API, so they can
-- be unit-tested outside the game. Seats are numbers (1..n); the session
-- maps seats to player names.
--
-- Required fields
--   id, name, version        identity; version must match between players
--   seats = { min, max }     how many players
--   NewState(numSeats, options, rng)        -> state
--   ActiveSeats(state)                      -> { seat, ... } who may move
--   IsLegalMove(state, seat, move)          -> ok, reason
--   ApplyMove(state, seat, move, rng)       -> events (mutates state)
--   Result(state)  -> nil while playing, else { winners = {seat...} }
--                     ({ winners = {} } means a draw). Extra fields allowed.
--   CreateView(parent, ctx)                 -> view (UI only, see below)
--
-- Optional fields
--   hidden = true            state contains secrets; ViewFor is required
--   ViewFor(state, seat)     what one seat (or nil = spectator) may see
--   Resign(state, seat)      -> result; default: other seats win
--   options = { { key, label, choices = {...}, default }, ... }
--   description              one line shown in the game list
--
-- A view is a table with :Render(snapshot) and optionally :Release().
-- ctx:SubmitMove(move) sends a move to the host.
local _, ns = ...
local BG = ns.BG

BG.games = {}
BG.gameOrder = {}

local REQUIRED = { "NewState", "ActiveSeats", "IsLegalMove", "ApplyMove", "Result", "CreateView" }

function BG:RegisterGame(def)
  assert(type(def) == "table", "RegisterGame expects a table")
  assert(type(def.id) == "string" and def.id ~= "", "game needs an id")
  assert(type(def.name) == "string", def.id .. ": game needs a name")
  assert(type(def.version) == "number", def.id .. ": game needs a numeric version")
  assert(type(def.seats) == "table" and def.seats.min and def.seats.max,
    def.id .. ": game needs seats = { min = n, max = n }")
  for _, field in ipairs(REQUIRED) do
    assert(type(def[field]) == "function", def.id .. ": missing function " .. field)
  end
  if def.hidden then
    assert(type(def.ViewFor) == "function", def.id .. ": hidden games must define ViewFor")
  end
  if not BG.games[def.id] then
    BG.gameOrder[#BG.gameOrder + 1] = def.id
  end
  def.options = def.options or {}
  BG.games[def.id] = def
  return def
end

function BG:GetGame(id)
  return BG.games[id]
end

-- Fill in defaults for any option the caller did not set.
function BG:ResolveOptions(game, chosen)
  local resolved = {}
  for _, opt in ipairs(game.options) do
    local value = chosen and chosen[opt.key]
    if value == nil or not BG.Util.IndexOf(opt.choices, value) then
      value = opt.default
    end
    resolved[opt.key] = value
  end
  return resolved
end
