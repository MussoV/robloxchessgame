--!strict
-- Pure chess rules. No Roblox APIs, so it can be unit tested anywhere.
-- Board is indexed board[file][rank], file 1..8 = a..h, rank 1..8.
-- Pieces can be missing (unfilled slots), so every rule must cope with that.

export type Color = "White" | "Black"
export type Kind = "K" | "Q" | "R" | "N" | "B" | "P"

export type Piece = {
	id: string,
	kind: Kind,
	color: Color,
	hasMoved: boolean,
}

export type Move = {
	fromFile: number,
	fromRank: number,
	toFile: number,
	toRank: number,
	isCapture: boolean,
	isEnPassant: boolean,
	isCastle: boolean,
	promotion: Kind?,
	-- filled for captures: where the captured piece actually stands (differs for en passant)
	capturedFile: number?,
	capturedRank: number?,
}

export type EnPassantInfo = { file: number, rank: number, victimFile: number, victimRank: number }

export type State = {
	board: { { Piece? } },
	turn: Color,
	enPassant: EnPassantInfo?,
	-- Chess Battles mode: kings can be attacked (the capture starts a duel), so moves that
	-- leave your own king attackable are allowed and there is no checkmate. Off = standard chess.
	kingCapture: boolean?,
}

local ChessRules = {}

local function other(color: Color): Color
	return if color == "White" then "Black" else "White"
end
ChessRules.other = other

local function inBounds(f: number, r: number): boolean
	return f >= 1 and f <= 8 and r >= 1 and r <= 8
end

function ChessRules.newState(): State
	local board = {}
	for f = 1, 8 do
		board[f] = {}
	end
	return { board = board, turn = "White", enPassant = nil, kingCapture = false }
end

function ChessRules.get(state: State, f: number, r: number): Piece?
	if not inBounds(f, r) then
		return nil
	end
	return state.board[f][r]
end

function ChessRules.place(state: State, piece: Piece, f: number, r: number)
	state.board[f][r] = piece
end

-- Standard start square for a fill-slot name like "K", "R_a", "P_e".
local FILES = { a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8 }
function ChessRules.slotSquare(slot: string, color: Color): (Kind, number, number)
	local kind = string.sub(slot, 1, 1) :: Kind
	local backRank = if color == "White" then 1 else 8
	local pawnRank = if color == "White" then 2 else 7
	if kind == "K" then
		return kind, 5, backRank
	elseif kind == "Q" then
		return kind, 4, backRank
	end
	local fileLetter = string.sub(slot, 3, 3)
	local file = FILES[fileLetter]
	assert(file, "bad slot " .. slot)
	return kind, file, if kind == "P" then pawnRank else backRank
end

local KNIGHT = { { 1, 2 }, { 2, 1 }, { 2, -1 }, { 1, -2 }, { -1, -2 }, { -2, -1 }, { -2, 1 }, { -1, 2 } }
local KING = { { 1, 0 }, { 1, 1 }, { 0, 1 }, { -1, 1 }, { -1, 0 }, { -1, -1 }, { 0, -1 }, { 1, -1 } }
local ROOK_DIRS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local BISHOP_DIRS = { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }

-- Is square (f, r) attacked by any piece of color `by`?
function ChessRules.isAttacked(state: State, f: number, r: number, by: Color): boolean
	local get = ChessRules.get
	-- pawns
	local dir = if by == "White" then 1 else -1
	for _, df in { -1, 1 } do
		local p = get(state, f - df, r - dir)
		if p and p.color == by and p.kind == "P" then
			return true
		end
	end
	for _, d in KNIGHT do
		local p = get(state, f + d[1], r + d[2])
		if p and p.color == by and p.kind == "N" then
			return true
		end
	end
	for _, d in KING do
		local p = get(state, f + d[1], r + d[2])
		if p and p.color == by and p.kind == "K" then
			return true
		end
	end
	local function ray(dirs, kindA: Kind)
		for _, d in dirs do
			local cf, cr = f + d[1], r + d[2]
			while inBounds(cf, cr) do
				local p = state.board[cf][cr]
				if p then
					if p.color == by and (p.kind == kindA or p.kind == "Q") then
						return true
					end
					break
				end
				cf += d[1]
				cr += d[2]
			end
		end
		return false
	end
	return ray(ROOK_DIRS, "R") or ray(BISHOP_DIRS, "B")
end

function ChessRules.findKing(state: State, color: Color): (number?, number?)
	for f = 1, 8 do
		for r = 1, 8 do
			local p = state.board[f][r]
			if p and p.kind == "K" and p.color == color then
				return f, r
			end
		end
	end
	return nil, nil
end

function ChessRules.inCheck(state: State, color: Color): boolean
	local kf, kr = ChessRules.findKing(state, color)
	if not kf or not kr then
		return false
	end
	return ChessRules.isAttacked(state, kf, kr, other(color))
end

local function newMove(ff: number, fr: number, tf: number, tr: number): Move
	return {
		fromFile = ff,
		fromRank = fr,
		toFile = tf,
		toRank = tr,
		isCapture = false,
		isEnPassant = false,
		isCastle = false,
		promotion = nil,
		capturedFile = nil,
		capturedRank = nil,
	}
end

-- Moves that follow piece movement rules, ignoring whether the own king ends in check.
function ChessRules.pseudoMoves(state: State, f: number, r: number): { Move }
	local piece = ChessRules.get(state, f, r)
	local moves: { Move } = {}
	if not piece then
		return moves
	end
	local color = piece.color

	local function addTarget(tf: number, tr: number): boolean
		-- returns true if the ray should continue
		if not inBounds(tf, tr) then
			return false
		end
		local target = state.board[tf][tr]
		if target == nil then
			table.insert(moves, newMove(f, r, tf, tr))
			return true
		end
		if target.color ~= color then
			local m = newMove(f, r, tf, tr)
			m.isCapture = true
			m.capturedFile, m.capturedRank = tf, tr
			table.insert(moves, m)
		end
		return false
	end

	local function slide(dirs)
		for _, d in dirs do
			local tf, tr = f + d[1], r + d[2]
			while addTarget(tf, tr) do
				tf += d[1]
				tr += d[2]
			end
		end
	end

	local kind = piece.kind
	if kind == "N" then
		for _, d in KNIGHT do
			addTarget(f + d[1], r + d[2])
		end
	elseif kind == "B" then
		slide(BISHOP_DIRS)
	elseif kind == "R" then
		slide(ROOK_DIRS)
	elseif kind == "Q" then
		slide(ROOK_DIRS)
		slide(BISHOP_DIRS)
	elseif kind == "K" then
		for _, d in KING do
			addTarget(f + d[1], r + d[2])
		end
		-- castling
		if not piece.hasMoved and not ChessRules.inCheck(state, color) then
			local enemy = other(color)
			-- kingside: rook on h, f and g empty and not attacked
			local rk = ChessRules.get(state, 8, r)
			if rk and rk.kind == "R" and rk.color == color and not rk.hasMoved
				and not state.board[6][r] and not state.board[7][r]
				and not ChessRules.isAttacked(state, 6, r, enemy)
				and not ChessRules.isAttacked(state, 7, r, enemy)
			then
				local m = newMove(f, r, 7, r)
				m.isCastle = true
				table.insert(moves, m)
			end
			-- queenside: rook on a, b c d empty, c d not attacked
			local rq = ChessRules.get(state, 1, r)
			if rq and rq.kind == "R" and rq.color == color and not rq.hasMoved
				and not state.board[2][r] and not state.board[3][r] and not state.board[4][r]
				and not ChessRules.isAttacked(state, 3, r, enemy)
				and not ChessRules.isAttacked(state, 4, r, enemy)
			then
				local m = newMove(f, r, 3, r)
				m.isCastle = true
				table.insert(moves, m)
			end
		end
	elseif kind == "P" then
		local dir = if color == "White" then 1 else -1
		local startRank = if color == "White" then 2 else 7
		local lastRank = if color == "White" then 8 else 1
		local function addPawn(m: Move)
			if m.toRank == lastRank then
				m.promotion = "Q" -- GUESS: auto-queen
			end
			table.insert(moves, m)
		end
		-- forward
		if inBounds(f, r + dir) and not state.board[f][r + dir] then
			addPawn(newMove(f, r, f, r + dir))
			if r == startRank and not state.board[f][r + 2 * dir] then
				addPawn(newMove(f, r, f, r + 2 * dir))
			end
		end
		-- captures
		for _, df in { -1, 1 } do
			local tf, tr = f + df, r + dir
			if inBounds(tf, tr) then
				local target = state.board[tf][tr]
				if target and target.color ~= color then
					local m = newMove(f, r, tf, tr)
					m.isCapture = true
					m.capturedFile, m.capturedRank = tf, tr
					addPawn(m)
				end
				local ep = state.enPassant
				if ep and ep.file == tf and ep.rank == tr then
					local victim = ChessRules.get(state, ep.victimFile, ep.victimRank)
					if victim and victim.color ~= color then
						local m = newMove(f, r, tf, tr)
						m.isCapture = true
						m.isEnPassant = true
						m.capturedFile, m.capturedRank = ep.victimFile, ep.victimRank
						addPawn(m)
					end
				end
			end
		end
	end
	return moves
end

-- Applies a move. Returns the captured piece, if any. Updates turn and en passant.
function ChessRules.applyMove(state: State, m: Move): Piece?
	local board = state.board
	local piece = board[m.fromFile][m.fromRank]
	assert(piece, "no piece on from-square")
	local captured: Piece? = nil
	if m.isCapture and m.capturedFile and m.capturedRank then
		captured = board[m.capturedFile][m.capturedRank]
		board[m.capturedFile][m.capturedRank] = nil
	end
	board[m.fromFile][m.fromRank] = nil
	board[m.toFile][m.toRank] = piece
	if m.isCastle then
		local r = m.fromRank
		if m.toFile == 7 then
			local rook = board[8][r]
			board[8][r] = nil
			board[6][r] = rook
			if rook then
				rook.hasMoved = true
			end
		else
			local rook = board[1][r]
			board[1][r] = nil
			board[4][r] = rook
			if rook then
				rook.hasMoved = true
			end
		end
	end
	if m.promotion then
		piece.kind = m.promotion
	end
	piece.hasMoved = true

	state.enPassant = nil
	if piece.kind == "P" and math.abs(m.toRank - m.fromRank) == 2 then
		state.enPassant = {
			file = m.fromFile,
			rank = (m.fromRank + m.toRank) // 2,
			victimFile = m.toFile,
			victimRank = m.toRank,
		}
	end
	state.turn = other(state.turn)
	return captured
end

-- Deep-ish copy so we can test a move without touching the real state.
function ChessRules.clone(state: State): State
	local s = ChessRules.newState()
	for f = 1, 8 do
		for r = 1, 8 do
			local p = state.board[f][r]
			if p then
				s.board[f][r] = { id = p.id, kind = p.kind, color = p.color, hasMoved = p.hasMoved }
			end
		end
	end
	s.turn = state.turn
	s.kingCapture = state.kingCapture
	local ep = state.enPassant
	if ep then
		s.enPassant = { file = ep.file, rank = ep.rank, victimFile = ep.victimFile, victimRank = ep.victimRank }
	end
	return s
end

-- Legal moves: pseudo moves that do not leave the mover's own king in check.
function ChessRules.legalMoves(state: State, f: number, r: number): { Move }
	local piece = ChessRules.get(state, f, r)
	if not piece then
		return {}
	end
	if state.kingCapture then
		return ChessRules.pseudoMoves(state, f, r)
	end
	local legal = {}
	for _, m in ChessRules.pseudoMoves(state, f, r) do
		local test = ChessRules.clone(state)
		ChessRules.applyMove(test, m)
		if not ChessRules.inCheck(test, piece.color) then
			table.insert(legal, m)
		end
	end
	return legal
end

function ChessRules.findLegalMove(state: State, ff: number, fr: number, tf: number, tr: number): Move?
	for _, m in ChessRules.legalMoves(state, ff, fr) do
		if m.toFile == tf and m.toRank == tr then
			return m
		end
	end
	return nil
end

function ChessRules.hasAnyLegalMove(state: State, color: Color): boolean
	for f = 1, 8 do
		for r = 1, 8 do
			local p = state.board[f][r]
			if p and p.color == color and #ChessRules.legalMoves(state, f, r) > 0 then
				return true
			end
		end
	end
	return false
end

-- True when neither side can ever checkmate: no pawns, rooks or queens left, and at most
-- king + one bishop or knight against king, or king + bishop against king + bishop with both
-- bishops on the same square color.
function ChessRules.insufficientMaterial(state: State): boolean
	local minors: { [Color]: { { kind: Kind, squareColor: number } } } = { White = {}, Black = {} }
	for f = 1, 8 do
		for r = 1, 8 do
			local p = state.board[f][r]
			if p and p.kind ~= "K" then
				if p.kind == "P" or p.kind == "R" or p.kind == "Q" then
					return false
				end
				table.insert(minors[p.color], { kind = p.kind, squareColor = (f + r) % 2 })
			end
		end
	end
	local w, b = minors.White, minors.Black
	if #w + #b <= 1 then
		return true -- K v K, K+B v K, K+N v K
	end
	if #w == 1 and #b == 1 and w[1].kind == "B" and b[1].kind == "B" then
		return w[1].squareColor == b[1].squareColor
	end
	return false
end

-- "ongoing" | "checkmate" | "stalemate" | "draw" | "kingLost", from the view of the side to move.
function ChessRules.status(state: State): string
	local kf = ChessRules.findKing(state, state.turn)
	if not kf then
		return "kingLost"
	end
	if not state.kingCapture and ChessRules.insufficientMaterial(state) then
		return "draw"
	end
	if ChessRules.hasAnyLegalMove(state, state.turn) then
		return "ongoing"
	end
	return if ChessRules.inCheck(state, state.turn) then "checkmate" else "stalemate"
end

-- Removes a piece by id (used when an attacker loses its duel, or a player leaves).
function ChessRules.removeById(state: State, id: string): Piece?
	for f = 1, 8 do
		for r = 1, 8 do
			local p = state.board[f][r]
			if p and p.id == id then
				state.board[f][r] = nil
				return p
			end
		end
	end
	return nil
end

function ChessRules.findById(state: State, id: string): (number?, number?)
	for f = 1, 8 do
		for r = 1, 8 do
			local p = state.board[f][r]
			if p and p.id == id then
				return f, r
			end
		end
	end
	return nil, nil
end

return ChessRules
