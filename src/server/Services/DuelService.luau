--!strict
-- Runs a 1v1 duel when a capture is attempted: moves both fighters to the arena, hands them
-- to CombatService (per-piece movesets from PieceKits), and reports the winner when someone's
-- duel HP hits 0, someone leaves or dies, or time runs out (defender wins).
--
-- Damage carries between duels within a match: the winner heals back half of what the duel
-- cost them (PieceKits.Common.winnerHealShare) and keeps the rest for their next duel.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local PieceKits = require(Shared:WaitForChild("PieceKits"))
local CombatMath = require(Shared:WaitForChild("CombatMath"))
local CombatService = require(script.Parent:WaitForChild("CombatService"))

export type DuelInfo = {
	attackerKind: string,
	defenderKind: string,
	enPassant: boolean, -- pawn attacker gets its bonus skill
}

export type Winner = "attacker" | "defender"

local DuelService = {}

local ARENA_CENTER = Vector3.new(0, 50, 400) -- GUESS: arena far from the board
local ARENA_SIZE = 80
local arena: Model? = nil

-- Damage each player carries from earlier duels this match.
local carried: { [Player]: number } = {}

-- Checkered floor: the Bishop's Same Color passive reads the tile color under him.
local function ensureArena(): Model
	if arena and arena.Parent then
		return arena
	end
	local model = Instance.new("Model")
	model.Name = "DuelArena"
	local tile = PieceKits.Common.arenaTile :: number
	local count = math.floor(ARENA_SIZE / tile)
	local corner = ARENA_CENTER - Vector3.new(ARENA_SIZE / 2, 0, ARENA_SIZE / 2)
	for x = 0, count - 1 do
		for z = 0, count - 1 do
			local p = Instance.new("Part")
			p.Anchored = true
			p.Size = Vector3.new(tile, 2, tile)
			p.Position = corner + Vector3.new((x + 0.5) * tile, -1, (z + 0.5) * tile)
			local color = CombatMath.tileColor(p.Position, ARENA_CENTER, tile)
			p.Color = if color == 0 then Color3.fromRGB(70, 70, 75) else Color3.fromRGB(215, 210, 200)
			p.Material = Enum.Material.Slate
			p.Parent = model
		end
	end
	model.Parent = Workspace
	arena = model
	return model
end

local function rootOf(player: Player): BasePart?
	local char = player.Character
	return if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
end

local function humanoidOf(player: Player): Humanoid?
	local char = player.Character
	return if char then char:FindFirstChildOfClass("Humanoid") else nil
end

local function maxHpOf(kind: string): number
	local kit = PieceKits.Kits[kind] or PieceKits.Kits.P
	return kit.maxHp
end

local function applyKit(player: Player, kind: string, enPassantBonus: boolean)
	player:SetAttribute("DuelKind", kind)
	player:SetAttribute("DuelTier", Config.DuelTier[kind] or 1)
	player:SetAttribute("DuelEnPassantBonus", enPassantBonus)
end

local function clearKit(player: Player)
	player:SetAttribute("DuelKind", nil)
	player:SetAttribute("DuelTier", nil)
	player:SetAttribute("DuelEnPassantBonus", nil)
end

-- Call at the start of each match.
function DuelService.resetMatch()
	table.clear(carried)
end

-- Damage a player currently carries (for UI or debugging).
function DuelService.carriedDamage(player: Player): number
	return carried[player] or 0
end

-- Either player may be nil (piece has nobody controlling it, e.g. they left): the side with a
-- player wins straight away.
function DuelService.start(attacker: Player?, defender: Player?, info: DuelInfo, onDone: (Winner) -> ())
	if not attacker or not attacker.Parent then
		onDone("defender")
		return
	end
	if not defender or not defender.Parent then
		onDone("attacker")
		return
	end

	ensureArena()
	local center = ARENA_CENTER + Vector3.new(0, 3, 0)
	local finished = false
	local connections: { RBXScriptConnection } = {}
	local duel: CombatService.Duel? = nil
	local enPassant = info.enPassant and info.attackerKind == "P"

	local startHp = {
		[attacker] = CombatMath.startingHp(maxHpOf(info.attackerKind), carried[attacker] or 0),
		[defender] = CombatMath.startingHp(maxHpOf(info.defenderKind), carried[defender] or 0),
	}

	local function finish(winner: Winner)
		if finished then
			return
		end
		finished = true
		for _, c in connections do
			c:Disconnect()
		end
		local hpLeft = if duel then CombatService.endDuel(duel) else {}
		clearKit(attacker)
		clearKit(defender)
		local winnerPlayer = if winner == "attacker" then attacker else defender
		local loserPlayer = if winner == "attacker" then defender else attacker
		local winnerKind = if winner == "attacker" then info.attackerKind else info.defenderKind
		local maxHp = maxHpOf(winnerKind)
		local endHp = hpLeft[winnerPlayer] or startHp[winnerPlayer]
		carried[winnerPlayer] = CombatMath.carryAfterWin(maxHp, startHp[winnerPlayer], endHp, PieceKits.Common.winnerHealShare :: number)
		carried[loserPlayer] = nil
		Remotes.DuelEnded:FireAllClients(winnerPlayer.UserId)
		onDone(winner)
	end

	-- Spawn points. En passant: the pawn starts behind and to the side of the defender,
	-- mirroring how en passant comes from beside the captured pawn (GUESS).
	local spots: { [Player]: CFrame } = {}
	if enPassant then
		local dPos = center + Vector3.new(10, 0, 0)
		local aPos = dPos + Vector3.new(8, 0, 6)
		spots[defender] = CFrame.lookAt(dPos, center + Vector3.new(-20, 0, 0))
		spots[attacker] = CFrame.lookAt(aPos, dPos)
	else
		spots[attacker] = CFrame.lookAt(center + Vector3.new(-20, 0, 0), center)
		spots[defender] = CFrame.lookAt(center + Vector3.new(20, 0, 0), center)
	end

	for _, pl in { attacker, defender } do
		local root = rootOf(pl)
		local hum = humanoidOf(pl)
		if not root or not hum or hum.Health <= 0 then
			-- someone without a live character cannot fight
			task.defer(finish, if pl == attacker then "defender" else "attacker")
			return
		end
		root.Anchored = false
		root.AssemblyLinearVelocity = Vector3.zero
		root.CFrame = spots[pl]
		table.insert(connections, hum.Died:Connect(function()
			finish(if pl == attacker then "defender" else "attacker")
		end))
	end

	applyKit(attacker, info.attackerKind, enPassant)
	applyKit(defender, info.defenderKind, false)

	duel = CombatService.startDuel(attacker, defender, {
		attackerKind = info.attackerKind,
		defenderKind = info.defenderKind,
		enPassant = enPassant,
		attackerHp = startHp[attacker],
		defenderHp = startHp[defender],
		center = ARENA_CENTER,
		half = ARENA_SIZE / 2,
	}, function(loser: Player)
		finish(if loser == attacker then "defender" else "attacker")
	end)

	table.insert(connections, Players.PlayerRemoving:Connect(function(pl)
		if pl == attacker then
			finish("defender")
		elseif pl == defender then
			finish("attacker")
		end
	end))

	Remotes.DuelStarted:FireAllClients(attacker.UserId, defender.UserId, info)

	task.delay(Config.DuelTimeoutSeconds, function()
		finish("defender") -- timeout: the defender keeps the square
	end)
end

return DuelService
