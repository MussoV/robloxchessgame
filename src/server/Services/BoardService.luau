--!strict
-- Server-authoritative board. Owns the chess state, builds the board in the world, keeps each
-- player's character standing on its piece's square, validates every move request and hands
-- captures to DuelService.
--
-- Turn model: sides alternate as in chess. On a side's turn, any player of that side who is
-- allowed by the move rotation (see MoveRotation) may move their own piece; the first legal
-- move wins. If nobody moves within Config.TurnSeconds, the turn passes to the other side and
-- that side's rotation resets (GUESS, so AFK teammates can't freeze the team).

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ChessRules = require(Shared:WaitForChild("ChessRules"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local MoveRotation = require(Shared:WaitForChild("MoveRotation"))
local DuelService = require(script.Parent:WaitForChild("DuelService"))

type Color = ChessRules.Color
type State = ChessRules.State

export type Assignment = { color: Color, slot: string }
export type EndResult = { winner: Color?, reason: string }

local BoardService = {}

local state: State? = nil
local active = false
local busy = false -- true while a duel is running
local turnToken = 0
local turnEndsAt = 0
local ownerOf: { [string]: Player } = {} -- piece id -> player
local pieceOf: { [Player]: string } = {} -- player -> piece id
local lastRequest: { [Player]: number } = {}
local connections: { RBXScriptConnection } = {}
local boardFolder: Folder? = nil
local onEnd: ((EndResult) -> ())? = nil
local rotation = MoveRotation.new()

-- Pieces on `color` that a player controls and that have at least one legal move.
local function candidates(color: Color): { string }
	local out = {}
	local s = state
	if not s then
		return out
	end
	for f = 1, 8 do
		for r = 1, 8 do
			local p = s.board[f][r]
			if p and p.color == color and ownerOf[p.id] and #ChessRules.legalMoves(s, f, r) > 0 then
				table.insert(out, p.id)
			end
		end
	end
	return out
end

local function squareCenter(f: number, r: number): Vector3
	local s = Config.SquareSize
	return Config.BoardOrigin + Vector3.new((f - 0.5) * s, 0, -(r - 0.5) * s)
end

local function buildBoard()
	if boardFolder then
		boardFolder:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "ChessBoard"
	for f = 1, 8 do
		for r = 1, 8 do
			local p = Instance.new("Part")
			p.Name = string.format("%s%d", string.sub("abcdefgh", f, f), r)
			p.Anchored = true
			p.Size = Vector3.new(Config.SquareSize, 1, Config.SquareSize)
			p.Position = squareCenter(f, r)
			p.Color = if (f + r) % 2 == 0 then Color3.fromRGB(60, 60, 60) else Color3.fromRGB(230, 230, 220)
			p.Material = Enum.Material.SmoothPlastic
			p:SetAttribute("File", f)
			p:SetAttribute("Rank", r)
			p.Parent = folder
		end
	end
	folder.Parent = Workspace
	boardFolder = folder
end

local function placeCharacter(player: Player)
	if not state then
		return
	end
	local id = pieceOf[player]
	if not id then
		return
	end
	local f, r = ChessRules.findById(state, id)
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if f and r and root then
		root.Anchored = true
		root.CFrame = CFrame.new(squareCenter(f, r) + Vector3.new(0, 4, 0))
	end
end

local function placeAll()
	for player in pieceOf do
		placeCharacter(player)
	end
end

local function snapshot()
	local pieces = {}
	local turnCandidates = if state and active then candidates(state.turn) else {}
	if state then
		for f = 1, 8 do
			for r = 1, 8 do
				local p = state.board[f][r]
				if p then
					local owner = ownerOf[p.id]
					table.insert(pieces, {
						id = p.id,
						kind = p.kind,
						color = p.color,
						file = f,
						rank = r,
						userId = if owner then owner.UserId else 0,
						-- true = already moved this cycle and must wait for teammates
						waiting = p.color == state.turn
							and not MoveRotation.canMove(rotation, p.color, p.id, turnCandidates),
					})
				end
			end
		end
	end
	return {
		phase = if active then "Match" else "Idle",
		turn = if state then state.turn else nil,
		turnEndsAt = turnEndsAt,
		inDuel = busy,
		pieces = pieces,
	}
end

local function broadcast()
	Remotes.StateUpdate:FireAllClients(snapshot())
end

local function eliminate(player: Player?)
	if not player then
		return
	end
	local id = pieceOf[player]
	if id then
		ownerOf[id] = nil
	end
	pieceOf[player] = nil
	player:SetAttribute("PieceId", nil)
	player.Team = nil -- GUESS: eliminated players go back to lobby as spectators
	player:LoadCharacter()
end

local function finishMatch(winner: Color?, reason: string)
	if not active then
		return
	end
	active = false
	turnToken += 1
	broadcast()
	local cb = onEnd
	if cb then
		cb({ winner = winner, reason = reason })
	end
end

local startTurn: () -> ()

local function checkGameOver(): boolean
	local s = state
	if not s then
		return true
	end
	for _, color: Color in { "White", "Black" } do
		if not ChessRules.findKing(s, color) then
			finishMatch(ChessRules.other(color), "king defeated in a duel")
			return true
		end
	end
	local status = ChessRules.status(s)
	if status == "checkmate" then
		finishMatch(ChessRules.other(s.turn), "checkmate")
		return true
	elseif status == "stalemate" then
		finishMatch(nil, "stalemate")
		return true
	elseif status == "draw" then
		finishMatch(nil, "draw: not enough pieces to checkmate")
		return true
	end
	return false
end

startTurn = function()
	if not active or not state then
		return
	end
	turnToken += 1
	local myToken = turnToken
	turnEndsAt = Workspace:GetServerTimeNow() + Config.TurnSeconds
	broadcast()
	task.delay(Config.TurnSeconds, function()
		if active and not busy and turnToken == myToken and state then
			-- nobody moved: pass the turn and reset that side's rotation (GUESS)
			MoveRotation.reset(rotation, state.turn)
			state.turn = ChessRules.other(state.turn)
			state.enPassant = nil
			if not checkGameOver() then
				startTurn()
			end
		end
	end)
end

local function afterMove()
	placeAll()
	if not checkGameOver() then
		startTurn()
	end
end

local function isSquare(n: any): boolean
	return typeof(n) == "number" and n == n and n % 1 == 0 and n >= 1 and n <= 8
end

local function canAct(player: Player): (boolean, number?, number?)
	local s = state
	if not active or busy or not s then
		return false
	end
	local id = pieceOf[player]
	if not id then
		return false
	end
	local f, r = ChessRules.findById(s, id)
	if not f or not r then
		return false
	end
	local piece = s.board[f][r]
	if not piece or piece.color ~= s.turn then
		return false
	end
	if not MoveRotation.canMove(rotation, piece.color, id, candidates(piece.color)) then
		return false -- already moved; teammates go first
	end
	return true, f, r
end

local function onRequestMove(player: Player, toFile: any, toRank: any)
	local now = os.clock()
	if (lastRequest[player] or 0) + 0.25 > now then
		return
	end
	lastRequest[player] = now
	if not isSquare(toFile) or not isSquare(toRank) then
		return
	end
	local ok, f, r = canAct(player)
	local s = state
	if not ok or not f or not r or not s then
		return
	end
	local move = ChessRules.findLegalMove(s, f, r, toFile, toRank)
	if not move then
		return
	end
	local mover = s.board[f][r] :: ChessRules.Piece
	-- A capture attempt counts as this player's move even if they lose the duel.
	MoveRotation.record(rotation, mover.color, mover.id, candidates(mover.color))

	if not move.isCapture then
		ChessRules.applyMove(s, move)
		afterMove()
		return
	end

	-- Capture: duel decides it.
	local attackerPiece = s.board[f][r]
	local defenderPiece = s.board[move.capturedFile :: number][move.capturedRank :: number]
	if not attackerPiece or not defenderPiece then
		return
	end
	local attackerId, defenderId = attackerPiece.id, defenderPiece.id
	local defenderPlayer = ownerOf[defenderId]
	busy = true
	turnToken += 1 -- stop the turn timer
	broadcast()

	DuelService.start(player, defenderPlayer, {
		attackerKind = attackerPiece.kind,
		defenderKind = defenderPiece.kind,
		enPassant = move.isEnPassant,
	}, function(winner)
		busy = false
		local cur = state
		if not active or not cur then
			return
		end
		if winner == "attacker" then
			-- The board may not have changed during the duel (turns are paused), so the move is
			-- still valid. Re-check anyway in case the attacker left.
			if ChessRules.findById(cur, attackerId) then
				ChessRules.applyMove(cur, move)
			else
				cur.turn = ChessRules.other(cur.turn)
				cur.enPassant = nil
			end
			eliminate(defenderPlayer)
		else
			-- GUESS: a failed capture removes the attacker and the defender stays put.
			ChessRules.removeById(cur, attackerId)
			cur.turn = ChessRules.other(cur.turn)
			cur.enPassant = nil
			eliminate(ownerOf[attackerId])
		end
		afterMove()
	end)
end

local function onGetLegalMoves(player: Player)
	local ok, f, r = canAct(player)
	local s = state
	if not ok or not f or not r or not s then
		return {}
	end
	local out = {}
	for _, m in ChessRules.legalMoves(s, f, r) do
		table.insert(out, { file = m.toFile, rank = m.toRank, capture = m.isCapture })
	end
	return out
end

-- assignments: player -> { color, slot }. Calls `whenEnded` once the match is decided.
function BoardService.startMatch(assignments: { [Player]: Assignment }, whenEnded: (EndResult) -> ())
	local s = ChessRules.newState()
	s.kingCapture = Config.KingCanBeCaptured
	ownerOf, pieceOf = {}, {}
	for player, a in assignments do
		local kind, f, r = ChessRules.slotSquare(a.slot, a.color)
		local id = a.color .. "_" .. a.slot
		ChessRules.place(s, { id = id, kind = kind, color = a.color, hasMoved = false }, f, r)
		ownerOf[id] = player
		pieceOf[player] = id
		player:SetAttribute("PieceId", id)
	end
	state = s
	DuelService.resetMatch() -- damage carried from duels starts at 0 each match
	rotation = MoveRotation.new()
	onEnd = whenEnded
	active = true
	busy = false
	buildBoard()
	placeAll()
	if not checkGameOver() then -- e.g. only kings: automatic draw
		startTurn()
	end
end

function BoardService.isActive(): boolean
	return active
end

function BoardService.stop()
	active = false
	turnToken += 1
	for player in pieceOf do
		player:SetAttribute("PieceId", nil)
	end
	ownerOf, pieceOf = {}, {}
	state = nil
	broadcast()
end

function BoardService.init()
	table.insert(connections, Remotes.RequestMove.OnServerEvent:Connect(onRequestMove))
	Remotes.GetLegalMoves.OnServerInvoke = onGetLegalMoves

	local function hookCharacter(player: Player)
		table.insert(connections, player.CharacterAdded:Connect(function()
			task.defer(function()
				if active and not busy then
					placeCharacter(player)
				end
			end)
		end))
	end
	for _, p in Players:GetPlayers() do
		hookCharacter(p)
	end
	table.insert(connections, Players.PlayerAdded:Connect(hookCharacter))

	table.insert(connections, Players.PlayerRemoving:Connect(function(player)
		lastRequest[player] = nil
		local id = pieceOf[player]
		if id then
			-- GUESS: the piece stays on the board with nobody controlling it; capturing it needs
			-- no duel.
			ownerOf[id] = nil
			pieceOf[player] = nil
			if active then
				broadcast()
			end
		end
	end))
end

return BoardService
