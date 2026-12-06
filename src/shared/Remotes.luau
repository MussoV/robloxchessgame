--!strict
-- Single place that names every remote. The server creates them, clients wait for them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local EVENTS = { "ChoosePiece", "RequestMove", "StateUpdate", "DuelStarted", "DuelEnded", "CombatInput", "CombatFeedback" }
local FUNCTIONS = { "GetLegalMoves" }

local folder: Folder
if RunService:IsServer() then
	local existing = ReplicatedStorage:FindFirstChild("Remotes")
	if existing then
		folder = existing :: Folder
	else
		folder = Instance.new("Folder")
		folder.Name = "Remotes"
		folder.Parent = ReplicatedStorage
	end
	for _, name in EVENTS do
		if not folder:FindFirstChild(name) then
			local e = Instance.new("RemoteEvent")
			e.Name = name
			e.Parent = folder
		end
	end
	for _, name in FUNCTIONS do
		if not folder:FindFirstChild(name) then
			local f = Instance.new("RemoteFunction")
			f.Name = name
			f.Parent = folder
		end
	end
else
	folder = ReplicatedStorage:WaitForChild("Remotes") :: Folder
end

local function ev(name: string): RemoteEvent
	return folder:WaitForChild(name) :: RemoteEvent
end
local function fn(name: string): RemoteFunction
	return folder:WaitForChild(name) :: RemoteFunction
end

return {
	ChoosePiece = ev("ChoosePiece"), -- client -> server: preferred piece kind in lobby
	RequestMove = ev("RequestMove"), -- client -> server: (toFile, toRank) for your own piece
	StateUpdate = ev("StateUpdate"), -- server -> clients: phase, board snapshot, turn, timers
	DuelStarted = ev("DuelStarted"), -- server -> clients
	DuelEnded = ev("DuelEnded"), -- server -> clients
	CombatInput = ev("CombatInput"), -- client -> server: (action, arg1, arg2) during a duel
	CombatFeedback = ev("CombatFeedback"), -- server -> clients: (attackerId, targetId, skillName, damage, outcome)
	GetLegalMoves = fn("GetLegalMoves"), -- client -> server: legal targets for your piece
}
