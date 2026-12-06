--!strict
-- Runs a 1v1 duel when a capture is attempted. This first version only does the plumbing:
-- move both fighters to an arena, wait until one dies (or leaves, or time runs out), report
-- the winner. The per-piece movesets (queen > rook = knight = bishop > king > pawn, extra pawn
-- skill on en passant) plug in at `applyKit` and are a separate piece of work.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

export type DuelInfo = {
	attackerKind: string,
	defenderKind: string,
	enPassant: boolean, -- pawn attacker gets its bonus skill
}

export type Winner = "attacker" | "defender"

local DuelService = {}

local ARENA_CENTER = Vector3.new(0, 50, 400) -- GUESS: arena far from the board
local arena: Part? = nil

local function ensureArena(): Part
	if arena and arena.Parent then
		return arena
	end
	local p = Instance.new("Part")
	p.Name = "DuelArena"
	p.Anchored = true
	p.Size = Vector3.new(80, 2, 80)
	p.Position = ARENA_CENTER
	p.Material = Enum.Material.Slate
	p.Parent = Workspace
	arena = p
	return p
end

local function rootOf(player: Player): BasePart?
	local char = player.Character
	return if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
end

local function humanoidOf(player: Player): Humanoid?
	local char = player.Character
	return if char then char:FindFirstChildOfClass("Humanoid") else nil
end

-- Hook for the fighting system. Tier lets the fight code scale damage/skills per piece.
local function applyKit(player: Player, kind: string, enPassantBonus: boolean)
	player:SetAttribute("DuelKind", kind)
	player:SetAttribute("DuelTier", Config.DuelTier[kind] or 1)
	player:SetAttribute("DuelEnPassantBonus", enPassantBonus)
	-- TODO: give the piece's moveset (tools / skill module) here.
end

local function clearKit(player: Player)
	player:SetAttribute("DuelKind", nil)
	player:SetAttribute("DuelTier", nil)
	player:SetAttribute("DuelEnPassantBonus", nil)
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

	local center = ensureArena().Position + Vector3.new(0, 4, 0)
	local finished = false
	local connections: { RBXScriptConnection } = {}

	local function finish(winner: Winner)
		if finished then
			return
		end
		finished = true
		for _, c in connections do
			c:Disconnect()
		end
		clearKit(attacker)
		clearKit(defender)
		local winnerPlayer = if winner == "attacker" then attacker else defender
		local hum = humanoidOf(winnerPlayer)
		if hum then
			hum.Health = hum.MaxHealth
		end
		Remotes.DuelEnded:FireAllClients(winnerPlayer.UserId)
		onDone(winner)
	end

	for i, pl in { attacker, defender } do
		local root = rootOf(pl)
		local hum = humanoidOf(pl)
		if not root or not hum or hum.Health <= 0 then
			-- someone without a live character cannot fight
			task.defer(finish, if pl == attacker then "defender" else "attacker")
			return
		end
		root.Anchored = false
		local side = if i == 1 then -1 else 1
		local pos = center + Vector3.new(side * 20, 0, 0)
		root.CFrame = CFrame.lookAt(pos, center)
		hum.Health = hum.MaxHealth
		table.insert(connections, hum.Died:Connect(function()
			finish(if pl == attacker then "defender" else "attacker")
		end))
	end

	applyKit(attacker, info.attackerKind, info.enPassant and info.attackerKind == "P")
	applyKit(defender, info.defenderKind, false)

	table.insert(connections, Players.PlayerRemoving:Connect(function(pl)
		if pl == attacker then
			finish("defender")
		elseif pl == defender then
			finish("attacker")
		end
	end))

	Remotes.DuelStarted:FireAllClients(attacker.UserId, defender.UserId, info)

	task.delay(Config.DuelTimeoutSeconds, function()
		finish("defender") -- GUESS: a draw keeps the defender on its square
	end)
end

return DuelService
