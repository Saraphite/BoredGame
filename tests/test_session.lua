-- End-to-end tests: real core files in several simulated clients.
local H = ...

local ALICE, BOB = "Alice-Test", "Bob-Test"

local function setup()
  local world = H.NewWorld()
  local alice = H.NewClient(world, "Alice")
  local bob = H.NewClient(world, "Bob")
  local carol = H.NewClient(world, "Carol")
  world:SetGroup({ alice, bob, carol })
  world:Run(6) -- let roster checks and login timers settle
  return world, alice, bob, carol
end

local function startGame()
  local world, alice, bob, carol = setup()
  local ok, why = alice.BG.Session:Host("connect4", { size = "7x6" })
  H.ok(ok, why)
  world:Run(1)
  local sid = alice:Session().sid
  ok, why = bob.BG.Session:Join(sid)
  H.ok(ok, why)
  world:Run(3)
  return world, alice, bob, carol
end

local function drop(world, client, col)
  client.BG.Session:SubmitMove({ col = col })
  world:Run(3)
end

local function cell(client, row, col)
  local view = client:Session().view
  return view.cells[(row - 1) * view.cols + col]
end

return {
  { "invite, join and auto-start", function()
    local world, alice, bob, carol = setup()
    H.ok(alice.BG.Session:Host("connect4"), "host")
    world:Run(1)
    H.eq(bob.fired.INVITE_RECEIVED, 1, "bob was invited")
    H.eq(carol.fired.INVITE_RECEIVED, 1, "carol was invited")
    local sid = alice:Session().sid
    H.ok(bob.BG.Session:Join(sid), "bob joins")
    world:Run(3)
    local a, b = alice:Session(), bob:Session()
    H.eq(a.status, "playing", "alice playing")
    H.eq(b.status, "playing", "bob playing")
    H.eq(a.mySeat, 1, "alice seat")
    H.eq(b.mySeat, 2, "bob seat")
    H.eq(b.host, ALICE, "bob knows the host")
    H.eq(b.active[1], 1, "seat 1 to move")
    H.eq(carol:Session(), nil, "carol is not seated")
    H.eq(carol.BG.Session.invites[sid], nil, "carol's invite closed when the table filled")
  end },

  { "host checks and applies moves", function()
    local world, alice, bob = startGame()
    drop(world, bob, 1)
    H.eq(bob.fired.MOVE_REJECTED, 1, "out-of-turn move refused")
    H.eq(bob.fired["MOVE_REJECTED:args"][2], "it isn't your turn", "reason")
    drop(world, alice, 4)
    H.eq(cell(alice, 1, 4), 1, "alice sees her disc")
    H.eq(cell(bob, 1, 4), 1, "bob sees alice's disc")
    H.eq(bob:Session().seq, alice:Session().seq, "same snapshot")
    H.eq(bob:Session().active[1], 2, "bob to move")
    drop(world, bob, 9)
    H.eq(bob.fired.MOVE_REJECTED, 2, "bad column refused")
    drop(world, bob, 4)
    H.eq(cell(alice, 2, 4), 2, "bob's disc stacked")
  end },

  { "a win ends the game and records stats", function()
    local world, alice, bob = startGame()
    for _, col in ipairs({ 1, 2, 1, 2, 1, 2 }) do
      drop(world, (alice:Session().active[1] == 1) and alice or bob, col)
    end
    drop(world, alice, 1)
    H.eq(alice:Session().status, "finished", "alice sees the end")
    H.eq(bob:Session().status, "finished", "bob sees the end")
    H.eq(bob:Session().result.winners[1], 1, "seat 1 won")
    H.eq(#bob:Session().result.line, 4, "winning line sent")
    H.eq(alice.env.BoardGamesDB.stats.connect4.w, 1, "alice's win counted")
    H.eq(bob.env.BoardGamesDB.stats.connect4.l, 1, "bob's loss counted")
  end },

  { "rematch swaps who goes first", function()
    local world, alice, bob = startGame()
    for _, col in ipairs({ 1, 2, 1, 2, 1, 2, 1 }) do
      drop(world, (alice:Session().active[1] == alice:Session().mySeat) and alice or bob, col)
    end
    H.ok(alice.BG.Session:Rematch(), "rematch")
    world:Run(3)
    H.eq(bob:Session().status, "playing", "new game")
    H.eq(bob:Session().mySeat, 1, "bob now seat 1")
    H.eq(alice:Session().mySeat, 2, "alice now seat 2")
    H.eq(bob:Session().active[1], 1, "bob moves first")
    H.eq(cell(bob, 1, 1), 0, "fresh board")
  end },

  { "a player who reloads gets the game back", function()
    local world, alice, bob = startGame()
    drop(world, alice, 3)
    local bob2 = bob:Reload()
    H.eq(bob2:Session(), nil, "fresh client knows nothing yet")
    world:Run(7)
    local s = bob2:Session()
    H.ok(s, "session restored")
    H.eq(s.status, "playing", "still playing")
    H.eq(s.mySeat, 2, "same seat")
    H.eq(cell(bob2, 1, 3), 1, "board restored")
    drop(world, bob2, 3)
    H.eq(cell(alice, 2, 3), 2, "and play continues")
  end },

  { "the host can reload without losing the game", function()
    local world, alice, bob = startGame()
    drop(world, alice, 5)
    drop(world, bob, 5)
    local seqBefore = bob:Session().seq
    local alice2 = alice:Reload()
    local s = alice2:Session()
    H.ok(s and s.isHost, "host session restored from saved variables")
    H.eq(cell(alice2, 2, 5), 2, "board restored")
    world:Run(7)
    H.ok(bob:Session().seq > seqBefore, "bob got a fresh snapshot")
    drop(world, alice2, 6)
    H.eq(cell(bob, 1, 6), 1, "play continues")
  end },

  { "leaving mid-game hands the win to the other player", function()
    local world, alice, bob = startGame()
    drop(world, alice, 1)
    bob.BG.Session:Leave("left the table")
    world:Run(3)
    local r = alice:Session().result
    H.eq(alice:Session().status, "finished", "game over")
    H.eq(r.winners[1], 1, "alice wins")
    H.eq(r.resigned, 2, "bob resigned")
    H.eq(r.why, "left the game", "reason")
    H.eq(bob:Session(), nil, "bob's table closed")
  end },

  { "no rematch with a player who closed the table", function()
    local world, alice, bob = startGame()
    bob.BG.Session:Resign()
    world:Run(3)
    H.eq(bob:Session().status, "finished", "bob resigned")
    bob.BG.Session:Leave("closed")
    world:Run(3)
    local ok, why = alice.BG.Session:Rematch()
    H.eq(ok, false, "rematch refused")
    H.eq(why, "Bob has left the table", "reason")
    H.eq(bob:Session(), nil, "bob stays out")
  end },

  { "leaving the group ends the game", function()
    local world, alice, bob, carol = startGame()
    world:SetGroup({ alice, carol })
    world:Run(3)
    H.eq(alice:Session().result.why, "left the group", "host noticed")
    H.eq(bob:Session(), nil, "bob's side closed")
  end },

  { "host closing the table ends it for everyone", function()
    local world, alice, bob = startGame()
    alice.BG.Session:Leave("closed")
    world:Run(3)
    H.eq(alice:Session(), nil, "alice closed")
    H.eq(bob:Session(), nil, "bob closed")
    H.ok((bob.fired.SESSION_ENDED or 0) >= 1, "bob was told")
  end },

  { "a late joiner is turned away", function()
    local world, alice, bob, carol = setup()
    alice.BG.Session:Host("connect4")
    world:Run(1)
    local sid = alice:Session().sid
    H.ok(bob.BG.Session:Join(sid), "bob joins")
    H.ok(carol.BG.Session:Join(sid), "carol tries at the same moment")
    world:Run(3)
    H.eq(bob:Session().status, "playing", "bob got the seat")
    H.eq(carol:Session(), nil, "carol was refused")
  end },

  { "mismatched game versions can't join", function()
    local world, alice, bob = setup()
    bob.BG.games.connect4.version = 2
    alice.BG.Session:Host("connect4")
    world:Run(1)
    local ok, why = bob.BG.Session:Join(alice:Session().sid)
    H.eq(ok, false, "join refused")
    H.eq(why, "Connect 4 versions differ", "reason")
  end },

  { "messages wait out a messaging lockdown", function()
    local world, alice, bob = startGame()
    alice.lockdown = true
    drop(world, alice, 4)
    H.eq(cell(alice, 1, 4), 1, "host applied the move")
    H.eq(cell(bob, 1, 4), 0, "but couldn't send it yet")
    alice.lockdown = false
    world:Run(3)
    H.eq(cell(bob, 1, 4), 1, "delivered once the lockdown lifted")
  end },

  { "hidden group names don't end the game", function()
    local world, alice, bob, carol = startGame()
    alice.secretNames = true
    world:SetGroup({ alice, bob, carol }) -- fires a roster update
    world:Run(3)
    H.eq(alice:Session().status, "playing", "nobody was kicked")
    alice.secretNames = false
    drop(world, alice, 2)
    H.eq(cell(bob, 1, 2), 1, "play continues")
  end },

  { "big messages are split and reassembled", function()
    local world, alice, bob = setup()
    local got
    bob.BG.Net:On("TEST", function(sender, msg) got = { sender = sender, data = msg.data } end)
    local data = string.rep("ab;|~\n", 200)
    local before = world.sent or 0
    alice.BG.Net:Whisper(BOB, { t = "TEST", data = data })
    world:Run(10)
    H.ok(got, "message arrived")
    H.eq(got.sender, ALICE, "sender")
    H.eq(got.data, data, "payload intact")
    H.ok((world.sent - before) > 1, "it was split")
  end },
}
