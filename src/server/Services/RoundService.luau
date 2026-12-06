--!strict
-- Lobby -> Match -> PostMatch loop. Splits players into White/Black (max 16 each), assigns
-- pieces by fill priority (with lobby piece picks honoured where possible) and starts the board.

local Players = game:GetService("Players")
local Teams = game:GetService("Teams")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local TeamFill = require(Shared:WaitForChild("TeamFill"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local BoardService = require(script.Parent:WaitForChild("BoardService"))

local RoundService = {}

local VALID_KINDS = { K = true, Q = true, R = true, N = true, B = true, P = true }
local preferences: { [Player]: string } = {}
local phase = "Lobby"

local function ensureTeam(name: string, color: BrickColor): Team
	local t = Teams:FindFirstChild(name) :: Team?
	if t then
		return t
	end
	local team = Instance.new("Team")
	team.Name = name
	team.TeamColor = color
	team.AutoAssignable = false
	team.Parent = Teams
	return team
end

local function ensureLobby()
	if Workspace:FindFirstChild("LobbySpawn") then
		return
	end
	local floor = Instance.new("Part")
	floor.Name = "LobbyFloor"
	floor.Anchored = true
	floor.Size = Vector3.new(60, 2, 60)
	floor.Position = Vector3.new(0, 0, -200)
	floor.Parent = Workspace
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Size = Vector3.new(8, 1, 8)
	spawn.Position = floor.Position + Vector3.new(0, 1.5, 0)
	spawn.Parent = Workspace
end

local function setPhase(name: string, endsAt: number?)
	phase = name
	Workspace:SetAttribute("Phase", name)
	Workspace:SetAttribute("PhaseEndsAt", endsAt or 0)
end

local function shuffled<T>(list: { T }): { T }
	local out = table.clone(list)
	local rng = Random.new()
	for i = #out, 2, -1 do
		local j = rng:NextInteger(1, i)
		out[i], out[j] = out[j], out[i]
	end
	return out
end

local function runMatch(whiteTeam: Team, blackTeam: Team)
	local teams = TeamFill.splitTeams(shuffled(Players:GetPlayers()), Config.MaxPerTeam)
	local assignments = {}
	for _, color in { "White", "Black" } do
		local list = if color == "White" then teams.White else teams.Black
		local slots = TeamFill.assignSlots(list, Config.FillOrder, preferences)
		for player, slot in slots do
			assignments[player] = { color = color, slot = slot }
			player.Team = if color == "White" then whiteTeam else blackTeam
		end
	end

	local done = false
	local result = nil
	BoardService.startMatch(assignments, function(r)
		result = r
		done = true
	end)
	setPhase("Match")
	while not done do
		task.wait(0.5)
		-- end early if one side has nobody left at all
		local w, b = #whiteTeam:GetPlayers(), #blackTeam:GetPlayers()
		if (w == 0 or b == 0) and not done then
			BoardService.stop()
			result = { winner = if w > 0 then "White" elseif b > 0 then "Black" else nil, reason = "other team left" }
			done = true
		end
	end
	return result
end

function RoundService.start()
	ensureLobby()
	local whiteTeam = ensureTeam("White", BrickColor.new("Institutional white"))
	local blackTeam = ensureTeam("Black", BrickColor.new("Really black"))

	Remotes.ChoosePiece.OnServerEvent:Connect(function(player, kind: any)
		if phase ~= "Lobby" then
			return
		end
		if typeof(kind) == "string" and VALID_KINDS[kind] then
			preferences[player] = kind
		elseif kind == nil then
			preferences[player] = nil
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		preferences[player] = nil
	end)

	while true do
		-- Lobby
		setPhase("Lobby")
		while #Players:GetPlayers() < Config.MinPlayersToStart do
			task.wait(1)
		end
		local endsAt = Workspace:GetServerTimeNow() + Config.IntermissionSeconds
		setPhase("Intermission", endsAt)
		while Workspace:GetServerTimeNow() < endsAt do
			task.wait(0.5)
		end
		if #Players:GetPlayers() < Config.MinPlayersToStart then
			continue
		end

		local result = runMatch(whiteTeam, blackTeam)
		Workspace:SetAttribute("LastWinner", result and result.winner or "Draw")
		Workspace:SetAttribute("LastReason", result and result.reason or "")
		setPhase("PostMatch", Workspace:GetServerTimeNow() + Config.PostMatchSeconds)
		task.wait(Config.PostMatchSeconds)

		BoardService.stop()
		table.clear(preferences)
		for _, p in Players:GetPlayers() do
			p.Team = nil
			p:LoadCharacter()
		end
	end
end

return RoundService
