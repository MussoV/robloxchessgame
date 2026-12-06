--!strict
-- Minimal client: shows phase/turn text, lets you pick a preferred piece in the lobby,
-- highlights your legal moves on your side's turn, and sends a move when you click a
-- highlighted square. The server re-checks everything.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local player = Players.LocalPlayer
local camera = Workspace.CurrentCamera

-- UI -----------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "ChessHud"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local label = Instance.new("TextLabel")
label.Size = UDim2.new(0.5, 0, 0, 40)
label.Position = UDim2.new(0.25, 0, 0, 10)
label.BackgroundTransparency = 0.4
label.BackgroundColor3 = Color3.new(0, 0, 0)
label.TextColor3 = Color3.new(1, 1, 1)
label.TextScaled = true
label.Text = ""
label.Parent = gui

local picker = Instance.new("Frame")
picker.Size = UDim2.new(0, 360, 0, 50)
picker.Position = UDim2.new(0.5, -180, 1, -70)
picker.BackgroundTransparency = 1
picker.Parent = gui
local layout = Instance.new("UIListLayout")
layout.FillDirection = Enum.FillDirection.Horizontal
layout.Padding = UDim.new(0, 6)
layout.Parent = picker

local NAMES = { K = "King", Q = "Queen", R = "Rook", N = "Knight", B = "Bishop", P = "Pawn" }
for _, kind in { "K", "Q", "R", "N", "B", "P" } do
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(0, 54, 1, 0)
	b.Text = NAMES[kind]
	b.TextScaled = true
	b.Parent = picker
	b.Activated:Connect(function()
		Remotes.ChoosePiece:FireServer(kind)
		label.Text = "Preferred piece: " .. NAMES[kind]
	end)
end

-- Board state ----------------------------------------------------------------
local latest: any = nil
local highlights: { Instance } = {}
local targets: { [string]: boolean } = {}
local fetchToken = 0

local function clearHighlights()
	for _, h in highlights do
		h:Destroy()
	end
	table.clear(highlights)
	table.clear(targets)
end

local function myPiece(snap: any): any
	for _, p in snap.pieces do
		if p.userId == player.UserId then
			return p
		end
	end
	return nil
end

local function refreshHighlights()
	clearHighlights()
	fetchToken += 1
	local token = fetchToken
	local snap = latest
	if not snap or snap.phase ~= "Match" or snap.inDuel then
		return
	end
	local mine = myPiece(snap)
	if not mine or mine.color ~= snap.turn or mine.waiting then
		return
	end
	local ok, moves = pcall(function()
		return Remotes.GetLegalMoves:InvokeServer()
	end)
	if not ok or token ~= fetchToken or typeof(moves) ~= "table" then
		return
	end
	local board = Workspace:FindFirstChild("ChessBoard")
	if not board then
		return
	end
	for _, m in moves do
		local name = string.format("%s%d", string.sub("abcdefgh", m.file, m.file), m.rank)
		local square = board:FindFirstChild(name)
		if square then
			local h = Instance.new("SelectionBox")
			h.Adornee = square :: BasePart
			h.Color3 = if m.capture then Color3.fromRGB(255, 60, 60) else Color3.fromRGB(60, 200, 255)
			h.LineThickness = 0.3
			h.Parent = square
			table.insert(highlights, h)
			targets[name] = true
		end
	end
end

local function updateLabel()
	local phase = Workspace:GetAttribute("Phase")
	local snap = latest
	if snap and snap.phase == "Match" then
		picker.Visible = false
		local mine = myPiece(snap)
		local who = if mine then (mine.color .. " " .. NAMES[mine.kind] .. " | ") else "Spectating | "
		if snap.inDuel then
			label.Text = who .. "Duel in progress"
		else
			local left = math.max(0, math.floor(snap.turnEndsAt - Workspace:GetServerTimeNow()))
			local yours = mine and mine.color == snap.turn
			local status = if not yours then tostring(snap.turn) .. " to move"
				elseif mine.waiting then "Wait: teammates must move first"
				else "Your side to move"
			label.Text = who .. status .. " (" .. left .. "s)"
		end
	else
		picker.Visible = phase == "Lobby" or phase == "Intermission"
		local endsAt = Workspace:GetAttribute("PhaseEndsAt") :: number?
		local left = if endsAt and endsAt > 0 then math.max(0, math.floor(endsAt - Workspace:GetServerTimeNow())) else nil
		if phase == "PostMatch" then
			label.Text = "Winner: " .. tostring(Workspace:GetAttribute("LastWinner")) .. " (" .. tostring(Workspace:GetAttribute("LastReason")) .. ")"
		elseif left then
			label.Text = tostring(phase) .. ": " .. left .. "s"
		else
			label.Text = "Waiting for players"
		end
	end
end

Remotes.StateUpdate.OnClientEvent:Connect(function(snap)
	latest = snap
	refreshHighlights()
	updateLabel()
end)

task.spawn(function()
	while true do
		updateLabel()
		task.wait(0.5)
	end
end)

-- Input ----------------------------------------------------------------------
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Include

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
		return
	end
	local board = Workspace:FindFirstChild("ChessBoard")
	if not board or next(targets) == nil then
		return
	end
	params.FilterDescendantsInstances = { board }
	local pos = input.Position
	local ray = camera:ViewportPointToRay(pos.X, pos.Y)
	local hit = Workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
	if hit and targets[hit.Instance.Name] then
		Remotes.RequestMove:FireServer(hit.Instance:GetAttribute("File"), hit.Instance:GetAttribute("Rank"))
	end
end)
