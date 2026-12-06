--!strict
-- Pure-logic tests for ChessRules, TeamFill, MoveRotation, CombatMath and PieceKits.
-- In Studio (Edit mode), paste in the command bar:
--   require(game.ServerStorage.Tests.RunAll)()
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local ChessRules = require(Shared.ChessRules)
local TeamFill = require(Shared.TeamFill)
local Config = require(Shared.Config)
local MoveRotation = require(Shared.MoveRotation)
local CombatMath = require(Shared.CombatMath)
local PieceKits = require(Shared.PieceKits)

local function sq(name: string): (number, number)
	return string.byte(name, 1) - 96, tonumber(string.sub(name, 2, 2)) :: number
end

local function fullBoard()
	local s = ChessRules.newState()
	for _, color in { "White", "Black" } do
		for _, slot in Config.FillOrder do
			local kind, f, r = ChessRules.slotSquare(slot, color :: any)
			ChessRules.place(s, { id = color .. slot, kind = kind, color = color :: any, hasMoved = false }, f, r)
		end
	end
	return s
end

local function put(s, kind, color, at: string, moved: boolean?)
	local f, r = sq(at)
	ChessRules.place(s, { id = color .. kind .. at, kind = kind, color = color, hasMoved = moved or false }, f, r)
end

local function play(s, from: string, to: string)
	local ff, fr = sq(from)
	local tf, tr = sq(to)
	local m = ChessRules.findLegalMove(s, ff, fr, tf, tr)
	assert(m, "illegal move " .. from .. "-" .. to)
	ChessRules.applyMove(s, m)
	return m
end

local function countMoves(s, color): number
	local n = 0
	for f = 1, 8 do
		for r = 1, 8 do
			local p = s.board[f][r]
			if p and p.color == color then
				n += #ChessRules.legalMoves(s, f, r)
			end
		end
	end
	return n
end

local tests: { { name: string, fn: () -> () } } = {}
local function test(name: string, fn: () -> ())
	table.insert(tests, { name = name, fn = fn })
end

test("start position has 20 legal moves", function()
	assert(countMoves(fullBoard(), "White") == 20)
end)

test("fool's mate is checkmate", function()
	local s = fullBoard()
	play(s, "f2", "f3")
	play(s, "e7", "e5")
	play(s, "g2", "g4")
	play(s, "d8", "h4")
	assert(ChessRules.status(s) == "checkmate", ChessRules.status(s))
end)

test("en passant is offered and flagged", function()
	local s = fullBoard()
	play(s, "e2", "e4")
	play(s, "a7", "a6")
	play(s, "e4", "e5")
	play(s, "d7", "d5")
	local m = play(s, "e5", "d6")
	assert(m.isEnPassant and m.isCapture)
	assert(m.capturedFile == 4 and m.capturedRank == 5)
	assert(s.board[4][5] == nil, "victim should be removed")
end)

test("en passant expires after one move", function()
	local s = fullBoard()
	play(s, "e2", "e4")
	play(s, "a7", "a6")
	play(s, "e4", "e5")
	play(s, "d7", "d5")
	play(s, "h2", "h3")
	play(s, "h7", "h6")
	assert(ChessRules.findLegalMove(s, 5, 5, 4, 6) == nil)
end)

test("castling both sides, blocked when passing through attack", function()
	local s = ChessRules.newState()
	put(s, "K", "White", "e1")
	put(s, "R", "White", "h1")
	put(s, "R", "White", "a1")
	put(s, "K", "Black", "e8")
	assert(ChessRules.findLegalMove(s, 5, 1, 7, 1), "kingside")
	assert(ChessRules.findLegalMove(s, 5, 1, 3, 1), "queenside")
	put(s, "R", "Black", "f8")
	assert(ChessRules.findLegalMove(s, 5, 1, 7, 1) == nil, "f1 attacked")
	local m = play(s, "e1", "c1")
	assert(m.isCastle and s.board[4][1] and s.board[4][1].kind == "R")
end)

test("pinned piece cannot leave the pin line", function()
	local s = ChessRules.newState()
	put(s, "K", "White", "e1")
	put(s, "B", "White", "e2")
	put(s, "R", "Black", "e8")
	put(s, "K", "Black", "a8")
	assert(#ChessRules.legalMoves(s, 5, 2) == 0)
end)

test("king capture mode: kings can attack each other and pins don't hold", function()
	local s = ChessRules.newState()
	s.kingCapture = true
	put(s, "K", "White", "e4")
	put(s, "K", "Black", "e6")
	play(s, "e4", "e5") -- next to the other king: illegal in standard chess
	local m = ChessRules.findLegalMove(s, 5, 6, 5, 5)
	assert(m and m.isCapture, "black king can capture the white king")

	local p = ChessRules.newState()
	p.kingCapture = true
	put(p, "K", "White", "e1")
	put(p, "B", "White", "e2")
	put(p, "R", "Black", "e8")
	put(p, "K", "Black", "a8")
	assert(#ChessRules.legalMoves(p, 5, 2) > 0, "pinned bishop may move")
end)

test("standard mode: a king can't step next to the other king", function()
	local s = ChessRules.newState()
	put(s, "K", "White", "e4")
	put(s, "K", "Black", "e6")
	assert(ChessRules.findLegalMove(s, 5, 4, 5, 5) == nil)
end)

test("automatic draw when nobody can checkmate", function()
	local s = ChessRules.newState()
	put(s, "K", "White", "e1")
	put(s, "K", "Black", "e8")
	assert(ChessRules.status(s) == "draw", "K v K")
	put(s, "N", "White", "b1")
	assert(ChessRules.status(s) == "draw", "K+N v K")
	put(s, "B", "Black", "c8")
	assert(ChessRules.status(s) == "ongoing", "K+N v K+B can still mate")

	local b = ChessRules.newState()
	put(b, "K", "White", "e1")
	put(b, "K", "Black", "e8")
	put(b, "B", "White", "c1")
	put(b, "B", "Black", "f8")
	assert(ChessRules.status(b) == "draw", "same-color bishops") -- c1 and f8 are both dark
	ChessRules.removeById(b, "BlackBf8")
	put(b, "B", "Black", "c8")
	assert(ChessRules.status(b) == "ongoing", "opposite-color bishops")

	local r = ChessRules.newState()
	put(r, "K", "White", "e1")
	put(r, "K", "Black", "e8")
	put(r, "R", "White", "a1")
	assert(ChessRules.status(r) == "ongoing", "K+R v K")
end)

test("pawn promotes to queen", function()
	local s = ChessRules.newState()
	put(s, "K", "White", "a1")
	put(s, "K", "Black", "h8")
	put(s, "P", "White", "c7", true)
	local m = play(s, "c7", "c8")
	assert(m.promotion == "Q" and s.board[3][8] and s.board[3][8].kind == "Q")
end)

test("partial board (missing pieces) still works", function()
	local s = ChessRules.newState()
	put(s, "K", "White", "e1")
	put(s, "K", "Black", "e8")
	put(s, "R", "White", "a1")
	assert(ChessRules.status(s) == "ongoing")
	ChessRules.removeById(s, "BlackKe8")
	s.turn = "Black"
	assert(ChessRules.status(s) == "kingLost")
end)

test("teams split evenly and cap at 16", function()
	local list = {}
	for i = 1, 33 do
		list[i] = i
	end
	local t = TeamFill.splitTeams(list, 16)
	assert(#t.White == 16 and #t.Black == 16 and #t.Spectators == 1)
	local t2 = TeamFill.splitTeams({ 1, 2, 3, 4, 5 }, 16)
	assert(#t2.White == 3 and #t2.Black == 2)
end)

test("fill priority: king, queen, rooks, knights, bishops, pawns", function()
	local slots = TeamFill.assignSlots({ "a", "b", "c", "d", "e" }, Config.FillOrder, nil)
	assert(slots.a == "K" and slots.b == "Q" and slots.c == "R_a" and slots.d == "R_h" and slots.e == "N_b")
end)

test("lobby picks honoured only inside the priority set", function()
	local slots = TeamFill.assignSlots({ "a", "b", "c" }, Config.FillOrder, { b = "K", c = "P" })
	assert(slots.b == "K", "b picked king")
	assert(slots.c ~= nil and string.sub(slots.c, 1, 1) ~= "P", "no pawn slot exists for a team of 3")
	assert(slots.a ~= nil and slots.a ~= slots.c)
end)

test("rotation: A moves, then B and C before A again", function()
	local rot = MoveRotation.new()
	local all = { "A", "B", "C" }
	assert(MoveRotation.canMove(rot, "White", "A", all))
	MoveRotation.record(rot, "White", "A", all)
	assert(not MoveRotation.canMove(rot, "White", "A", all), "A must wait")
	assert(MoveRotation.canMove(rot, "White", "B", all))
	MoveRotation.record(rot, "White", "B", all)
	assert(not MoveRotation.canMove(rot, "White", "A", all), "A still waits for C")
	MoveRotation.record(rot, "White", "C", all)
	assert(MoveRotation.canMove(rot, "White", "A", all), "everyone moved: A free again")
	MoveRotation.record(rot, "White", "A", all)
	assert(not MoveRotation.canMove(rot, "White", "A", all), "new cycle")
	assert(MoveRotation.canMove(rot, "White", "C", all))
end)

test("rotation: stuck teammates don't block the team", function()
	local rot = MoveRotation.new()
	MoveRotation.record(rot, "White", "A", { "A", "B" })
	-- B has no legal move right now, so only A is a candidate
	assert(MoveRotation.canMove(rot, "White", "A", { "A" }))
end)

test("rotation: teams are tracked separately", function()
	local rot = MoveRotation.new()
	MoveRotation.record(rot, "White", "A", { "A", "B" })
	assert(MoveRotation.canMove(rot, "Black", "A", { "A", "B" }))
end)

-- Duel combat ------------------------------------------------------------------------------
local function defender(overrides: { [string]: any }?)
	local d = {
		blocking = false,
		perfectBlock = false,
		blockedHits = 0,
		guardBreakAt = 4,
		blockReduction = 0.8,
		hp = 100,
		maxHp = 100,
		inCheck = false,
		inCheckThreshold = 0.3,
		inCheckReduction = 0.15,
	}
	for k, v in overrides or {} do
		(d :: any)[k] = v
	end
	return d :: any
end

local function near(a: number, b: number): boolean
	return math.abs(a - b) < 0.11
end

test("combat: plain hit deals full damage", function()
	local r = CombatMath.resolveHit({ damage = 10, fromFront = true }, defender())
	assert(r.outcome == "hit" and near(r.damage, 10))
end)

test("combat: block takes 80% less from the front, not from behind", function()
	local front = CombatMath.resolveHit({ damage = 10, fromFront = true }, defender({ blocking = true }))
	assert(front.outcome == "blocked" and near(front.damage, 2), "front " .. front.damage)
	local back = CombatMath.resolveHit({ damage = 10, fromFront = false }, defender({ blocking = true }))
	assert(back.outcome == "hit" and near(back.damage, 10))
end)

test("combat: perfect block negates, pierce ignores block", function()
	local p = CombatMath.resolveHit({ damage = 18, fromFront = true }, defender({ blocking = true, perfectBlock = true }))
	assert(p.outcome == "perfect" and p.damage == 0)
	local pierce = CombatMath.resolveHit({ damage = 16, fromFront = true, pierce = true }, defender({ blocking = true }))
	assert(pierce.outcome == "hit" and near(pierce.damage, 16))
end)

test("combat: 4th blocked hit breaks guard, Rook holds until the 6th", function()
	local r = CombatMath.resolveHit({ damage = 3, fromFront = true }, defender({ blocking = true, blockedHits = 3 }))
	assert(r.outcome == "guardbreak")
	local rook = CombatMath.resolveHit({ damage = 3, fromFront = true }, defender({ blocking = true, blockedHits = 3, guardBreakAt = 6 }))
	assert(rook.outcome == "blocked" and rook.blockedHits == 4)
	local gb = CombatMath.resolveHit({ damage = 18, fromFront = true, guardBreak = true }, defender({ blocking = true }))
	assert(gb.outcome == "guardbreak" and near(gb.damage, 18))
end)

test("combat: King takes 15% less only below 30% HP", function()
	local high = CombatMath.resolveHit({ damage = 10, fromFront = true }, defender({ inCheck = true, hp = 50 }))
	assert(near(high.damage, 10))
	local low = CombatMath.resolveHit({ damage = 10, fromFront = true }, defender({ inCheck = true, hp = 29 }))
	assert(near(low.damage, 8.5), "low " .. low.damage)
end)

test("combat: bonuses and reductions stack", function()
	-- promoted pawn (+20%) hitting a marked target (+6 flat): (10 + 6) * 1.2 = 19.2
	local r = CombatMath.resolveHit({ damage = 10, flat = 6, multiplier = 0.2, fromFront = true }, defender())
	assert(near(r.damage, 19.2), "bonus " .. r.damage)
	-- Royal Decree 30% and Shield 50% (front): 10 * 0.7 * 0.5 = 3.5
	local d = CombatMath.resolveHit({ damage = 10, fromFront = true }, defender({ reductions = { 0.3 }, frontalReductions = { 0.5 } }))
	assert(near(d.damage, 3.5), "reduced " .. d.damage)
	local fromBack = CombatMath.resolveHit({ damage = 10, fromFront = false }, defender({ frontalReductions = { 0.5 } }))
	assert(near(fromBack.damage, 10))
end)

test("combat: ultimate meter gains and caps at 100", function()
	assert(CombatMath.ultGain(0, 20, 0, 1, 0.5, 100) == 20)
	assert(CombatMath.ultGain(10, 0, 20, 1, 0.5, 100) == 20)
	assert(CombatMath.ultGain(95, 30, 0, 1, 0.5, 100) == 100)
end)

test("combat: winner heals half the HP lost and carries the rest", function()
	-- 110 max, started at 110, ended at 50: lost 60, heals 30 -> 80 HP, carries 30
	assert(near(CombatMath.carryAfterWin(110, 110, 50, 0.5), 30))
	-- started hurt (carrying 30 = 80 HP), ended at 60: lost 20, heals 10 -> 70, carries 40
	assert(near(CombatMath.carryAfterWin(110, 80, 60, 0.5), 40))
	assert(CombatMath.startingHp(110, 40) == 70)
	assert(CombatMath.startingHp(85, 500) == 1)
end)

test("combat: arena tiles alternate color", function()
	local c = Vector3.new(0, 0, 0)
	local a = CombatMath.tileColor(Vector3.new(1, 0, 1), c, 8)
	local b = CombatMath.tileColor(Vector3.new(9, 0, 1), c, 8)
	local d = CombatMath.tileColor(Vector3.new(9, 0, 9), c, 8)
	assert(a ~= b and a == d)
end)

test("combat: hit geometry helpers", function()
	assert(near(CombatMath.segmentDistance(Vector3.new(5, 0, 3), Vector3.new(0, 0, 0), Vector3.new(10, 0, 0)), 3))
	assert(CombatMath.isFront(Vector3.zero, Vector3.new(0, 0, -1), Vector3.new(0, 0, -5)))
	assert(not CombatMath.isFront(Vector3.zero, Vector3.new(0, 0, -1), Vector3.new(0, 0, 5)))
	local clamped = CombatMath.clampToArena(Vector3.new(100, 5, -100), Vector3.zero, 38)
	assert(clamped.X == 38 and clamped.Z == -38 and clamped.Y == 5)
end)

test("kits: every piece is complete and matches the strength tiers", function()
	for kind, tier in Config.DuelTier do
		local kit = PieceKits.Kits[kind]
		assert(kit, "missing kit " .. kind)
		assert(kit.tier == tier, kind .. " tier")
		assert(#kit.combo == 4, kind .. " combo")
		assert(kit.skills.G and kit.skills.G.cooldown == nil, kind .. " ultimate")
		for key, skill in kit.skills do
			assert(key == "G" or typeof(skill.cooldown) == "number", kind .. key .. " cooldown")
		end
	end
	assert(PieceKits.Kits.Q.skills.Y ~= nil, "queen has a 4th skill")
	for _, kind in { "R", "N", "B", "K", "P" } do
		assert(PieceKits.Kits[kind].skills.Y == nil, kind .. " has no 4th skill")
	end
	assert(PieceKits.Kits.P.skills.T.enPassantOnly == true, "pawn T is en passant only")
	local K = PieceKits.Kits
	assert(K.Q.maxHp > K.R.maxHp and K.R.maxHp == K.N.maxHp and K.N.maxHp == K.B.maxHp and K.P.maxHp < K.K.maxHp)
end)

return function()
	local passed, failed = 0, 0
	for _, t in tests do
		local ok, err = pcall(t.fn)
		if ok then
			passed += 1
		else
			failed += 1
			warn("FAIL " .. t.name .. ": " .. tostring(err))
		end
	end
	print(string.format("Chess Battles tests: %d passed, %d failed", passed, failed))
	return failed == 0
end
