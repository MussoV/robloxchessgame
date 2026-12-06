--!strict
-- Duel controls and a plain text HUD (logic first; real UI and effects come later).
-- Keys: left click light combo, hold F block, Q dash, E / R / T / Y skills, G ultimate.
-- The server decides everything; this script only sends intents and shows numbers.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local PieceKits = require(Shared:WaitForChild("PieceKits"))

local player = Players.LocalPlayer
local opponentId: number? = nil

local SKILL_KEYS = {
	[Enum.KeyCode.E] = "E",
	[Enum.KeyCode.R] = "R",
	[Enum.KeyCode.T] = "T",
	[Enum.KeyCode.Y] = "Y",
	[Enum.KeyCode.G] = "G",
}

local PIECE_NAMES = { K = "King", Q = "Queen", R = "Rook", N = "Knight", B = "Bishop", P = "Pawn" }

local function inDuel(): boolean
	return player:GetAttribute("DuelKind") ~= nil
end

local function moveDirection(): Vector3?
	local char = player.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if hum and hum.MoveDirection.Magnitude > 0.1 then
		return hum.MoveDirection
	end
	return nil
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not inDuel() then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		Remotes.CombatInput:FireServer("M1")
	elseif input.KeyCode == Enum.KeyCode.F then
		Remotes.CombatInput:FireServer("BlockStart")
	elseif input.KeyCode == Enum.KeyCode.Q then
		Remotes.CombatInput:FireServer("Dash", moveDirection())
	else
		local key = SKILL_KEYS[input.KeyCode]
		if key then
			local extra: any = moveDirection()
			if player:GetAttribute("DuelKind") == "N" and key == "E" then
				-- L-Leap: hold A to go left, otherwise right
				extra = if UserInputService:IsKeyDown(Enum.KeyCode.A) then "L" else "R"
			end
			Remotes.CombatInput:FireServer("Skill", key, extra)
		end
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.F and inDuel() then
		Remotes.CombatInput:FireServer("BlockEnd")
	end
end)

Remotes.DuelStarted.OnClientEvent:Connect(function(attackerId: number, defenderId: number)
	if attackerId == player.UserId then
		opponentId = defenderId
	elseif defenderId == player.UserId then
		opponentId = attackerId
	end
end)
Remotes.DuelEnded.OnClientEvent:Connect(function()
	opponentId = nil
end)

-- HUD ---------------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "DuelHud"
gui.ResetOnSpawn = false
gui.Enabled = false
gui.Parent = player:WaitForChild("PlayerGui")

local function makeLabel(pos: UDim2, size: UDim2, align: Enum.TextXAlignment): TextLabel
	local l = Instance.new("TextLabel")
	l.Position = pos
	l.Size = size
	l.BackgroundTransparency = 0.4
	l.BackgroundColor3 = Color3.new(0, 0, 0)
	l.TextColor3 = Color3.new(1, 1, 1)
	l.Font = Enum.Font.Code
	l.TextSize = 18
	l.TextXAlignment = align
	l.TextYAlignment = Enum.TextYAlignment.Top
	l.Text = ""
	l.Parent = gui
	return l
end

local mine = makeLabel(UDim2.new(0, 10, 1, -230), UDim2.new(0, 360, 0, 220), Enum.TextXAlignment.Left)
local theirs = makeLabel(UDim2.new(0.5, -180, 0, 60), UDim2.new(0, 360, 0, 30), Enum.TextXAlignment.Center)

local function cd(key: string, t: number): string
	local ready = (player:GetAttribute("DuelReady_" .. key) :: number?) or 0
	local left = ready - t
	return if left > 0 then string.format("%.1fs", left) else "ready"
end

local accum = 0
RunService.Heartbeat:Connect(function(dt)
	accum += dt
	if accum < 0.1 then
		return
	end
	accum = 0
	local kind = player:GetAttribute("DuelKind") :: string?
	gui.Enabled = kind ~= nil
	if not kind then
		return
	end
	local kit = PieceKits.Kits[kind]
	if not kit then
		return
	end
	local t = Workspace:GetServerTimeNow()
	local hp = (player:GetAttribute("DuelHP") :: number?) or 0
	local maxHp = (player:GetAttribute("DuelMaxHP") :: number?) or kit.maxHp
	local ult = (player:GetAttribute("DuelUlt") :: number?) or 0
	local promoted = t < ((player:GetAttribute("DuelPromotedUntil") :: number?) or 0)
	local lines = {
		string.format("%s (%s)  HP %d / %d", PIECE_NAMES[kind] or kind, kit.name, math.ceil(hp), maxHp),
		string.format("Ultimate %d / %d%s", ult, PieceKits.Common.ultMax, if ult >= PieceKits.Common.ultMax then "  READY (G)" else ""),
		string.format("[Q] Dash: %s   [F] Block   [Click] Combo", cd("Dash", t)),
	}
	for _, key in { "E", "R", "T", "Y" } do
		local skill = kit.skills[key]
		if key == "E" and promoted then
			skill = PieceKits.PromotedLance
		end
		if skill and not (skill.enPassantOnly and not player:GetAttribute("DuelEnPassantBonus")) then
			local extra = ""
			if skill.charges then
				extra = string.format(" (%d charges)", (player:GetAttribute("DuelCharges") :: number?) or 0)
			end
			table.insert(lines, string.format("[%s] %s: %s%s", key, skill.name, cd(key, t), extra))
		end
	end
	table.insert(lines, string.format("[G] %s", kit.skills.G.name))
	mine.Text = table.concat(lines, "\n")

	local opp = if opponentId then Players:GetPlayerByUserId(opponentId) else nil
	if opp then
		local ok = (opp:GetAttribute("DuelKind") :: string?) or "?"
		theirs.Text = string.format("%s: %s  HP %d / %d", opp.DisplayName, PIECE_NAMES[ok] or ok,
			math.ceil((opp:GetAttribute("DuelHP") :: number?) or 0), (opp:GetAttribute("DuelMaxHP") :: number?) or 0)
	else
		theirs.Text = ""
	end
end)
