--!strict
-- Pure-logic tests for ChessRules and TeamFill.
-- In Studio (Edit mode), paste in the command bar:
--   require(game.ServerStorage.Tests.RunAll)()
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local ChessRules = require(Shared.ChessRules)
local TeamFill = require(Shared.TeamFill)
local Config = require(Shared.Config)
local MoveRotation = require(Shared.MoveRotation)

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
	print(string.format("ChessRules/TeamFill tests: %d passed, %d failed", passed, failed))
	return failed == 0
end
