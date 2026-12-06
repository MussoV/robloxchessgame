--!strict
-- Server-authoritative 1v1 combat for duels. Clients only send intents through the
-- CombatInput remote ("M1", "BlockStart", "BlockEnd", "Dash", "Skill"); every cooldown,
-- hit check, damage number and HP value lives here.
--
-- A duel is always exactly two fighters, so hit checks are plain geometry against the one
-- opponent (no physics queries). Movement skills teleport the character along their path
-- (PivotTo); smooth motion and effects come later with the visuals.
--
-- Numbers come from PieceKits (design doc "Chess Battles: Duel Movesets v1").

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Debris = game:GetService("Debris")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local PieceKits = require(Shared:WaitForChild("PieceKits"))
local CombatMath = require(Shared:WaitForChild("CombatMath"))

type Skill = PieceKits.Skill
type Kit = PieceKits.Kit

local C = PieceKits.Common

export type Fighter = {
	player: Player,
	kind: string,
	kit: Kit,
	enPassant: boolean,
	duel: Duel,
	opponent: Fighter?,
	hp: number,
	maxHp: number,
	ult: number,
	ready: { [string]: number }, -- key -> server time when usable again
	charges: number, -- Knight L-Leap charges
	stunUntil: number,
	busyUntil: number,
	armorUntil: number,
	iframeUntil: number,
	blocking: boolean,
	blockStartedAt: number,
	perfectArmed: boolean,
	perfectReadyAt: number,
	blockedHits: number,
	comboIndex: number,
	lastSwingAt: number,
	nextSwingAt: number,
	counterUntil: number,
	counterSkill: Skill?,
	shieldUntil: number,
	decreeUntil: number,
	promotedUntil: number,
	gallopUntil: number,
	gallopReady: boolean,
	slowUntil: number,
	slowAmount: number,
	healUntil: number,
	markUntil: number,
	usedFirstDash: boolean,
	homeColor: number, -- Bishop: tile color he started on
}

export type Duel = {
	id: number,
	center: Vector3,
	half: number,
	fighters: { Fighter },
	walls: Folder,
	active: boolean,
	onKO: (loser: Player) -> (),
	heartbeat: RBXScriptConnection?,
}

export type DuelSetup = {
	attackerKind: string,
	defenderKind: string,
	enPassant: boolean,
	attackerHp: number,
	defenderHp: number,
	center: Vector3, -- arena floor center (top surface)
	half: number, -- half the arena width, in studs
}

local CombatService = {}

local fighters: { [Player]: Fighter } = {}
local inputBudget: { [Player]: { count: number, windowStart: number } } = {}
local nextDuelId = 0

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function rootOf(f: Fighter): BasePart?
	local char = f.player.Character
	return if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
end

local function humanoidOf(f: Fighter): Humanoid?
	local char = f.player.Character
	return if char then char:FindFirstChildOfClass("Humanoid") else nil
end

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else Vector3.new(0, 0, -1)
end

local function lookOf(f: Fighter): Vector3
	local root = rootOf(f)
	return if root then flat(root.CFrame.LookVector) else Vector3.new(0, 0, -1)
end

local function posOf(f: Fighter): Vector3?
	local root = rootOf(f)
	return if root then root.Position else nil
end

-- Attributes the client HUD reads.
local function publish(f: Fighter)
	local p = f.player
	p:SetAttribute("DuelHP", math.max(0, math.floor(f.hp * 10 + 0.5) / 10))
	p:SetAttribute("DuelMaxHP", f.maxHp)
	p:SetAttribute("DuelUlt", math.floor(f.ult))
	p:SetAttribute("DuelCharges", f.charges)
	p:SetAttribute("DuelPromotedUntil", f.promotedUntil)
	for key, t in f.ready do
		p:SetAttribute("DuelReady_" .. key, t)
	end
end

local function clearAttributes(p: Player)
	for _, name in { "DuelHP", "DuelMaxHP", "DuelUlt", "DuelCharges", "DuelPromotedUntil" } do
		p:SetAttribute(name, nil)
	end
	for _, key in { "E", "R", "T", "Y", "G", "Dash" } do
		p:SetAttribute("DuelReady_" .. key, nil)
	end
end

local function isStunned(f: Fighter, t: number): boolean
	return t < f.stunUntil
end

local function canAct(f: Fighter, t: number): boolean
	return f.duel.active and f.hp > 0 and not isStunned(f, t) and t >= f.busyUntil
end

-- Moves a fighter to `target` (flat), staying inside the arena. Walls stop the move unless
-- `passWalls` (Knight's Leaper passive).
local function moveTo(f: Fighter, target: Vector3, passWalls: boolean?): Vector3
	local root = rootOf(f)
	if not root then
		return target
	end
	local duel = f.duel
	local start = root.Position
	local dest = CombatMath.clampToArena(Vector3.new(target.X, start.Y, target.Z), duel.center, duel.half - 2)
	if not passWalls and #duel.walls:GetChildren() > 0 then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { duel.walls }
		local delta = dest - start
		if delta.Magnitude > 0.1 then
			local hit = Workspace:Raycast(start, delta, params)
			if hit then
				dest = hit.Position - delta.Unit * 2
				dest = Vector3.new(dest.X, start.Y, dest.Z)
			end
		end
	end
	local facing = root.CFrame.LookVector
	root.AssemblyLinearVelocity = Vector3.zero
	root:PivotTo(CFrame.lookAt(dest, dest + Vector3.new(facing.X, 0, facing.Z)))
	return dest
end

local function face(f: Fighter, at: Vector3)
	local root = rootOf(f)
	if root then
		local p = root.Position
		local d = Vector3.new(at.X - p.X, 0, at.Z - p.Z)
		if d.Magnitude > 0.1 then
			root:PivotTo(CFrame.lookAt(p, p + d))
		end
	end
end

-- Does a line from `a` to `b` cross a wall? (walls block projectiles)
local function lineBlocked(duel: Duel, a: Vector3, b: Vector3): boolean
	if #duel.walls:GetChildren() == 0 then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { duel.walls }
	return Workspace:Raycast(a, b - a, params) ~= nil
end

local function endIfKO(target: Fighter)
	if target.hp <= 0 and target.duel.active then
		target.duel.active = false
		local cb = target.duel.onKO
		task.defer(cb, target.player)
	end
end

local function stun(f: Fighter, seconds: number)
	if seconds <= 0 then
		return
	end
	f.stunUntil = math.max(f.stunUntil, now() + seconds)
	f.blocking = false
	f.blockedHits = 0
	f.counterUntil = 0
	f.healUntil = 0
end

local function knockback(target: Fighter, from: Vector3, studs: number)
	local p = posOf(target)
	if not p or studs <= 0 then
		return
	end
	local dir = flat(p - from)
	moveTo(target, p + dir * studs)
end

type HitOptions = {
	damage: number,
	stun: number?,
	knockback: number?,
	pierce: boolean?,
	guardBreak: boolean?,
	isSkill: boolean?, -- Bishop's Same Color bonus applies to skills only
	noCounter: boolean?,
	skillName: string?,
}

local strikeCounter: (Fighter, Fighter) -> ()

-- Applies one hit from `attacker` to `target`. Returns the outcome, or nil if it missed
-- (dodge frames, counter stance).
local function hit(attacker: Fighter, target: Fighter, opts: HitOptions): string?
	local t = now()
	if not attacker.duel.active or target.hp <= 0 then
		return nil
	end
	if t < target.iframeUntil then
		return nil
	end
	if not opts.noCounter and t < target.counterUntil and target.counterSkill then
		target.counterUntil = 0
		strikeCounter(target, attacker)
		return nil
	end

	local aPos, tPos = posOf(attacker), posOf(target)
	if not aPos or not tPos then
		return nil
	end

	local multiplier = 0
	if t < attacker.promotedUntil then
		multiplier += (attacker.kit.skills.G.damageBonus :: number)
	end
	if opts.isSkill and attacker.kit.passive == "SameColor"
		and CombatMath.tileColor(aPos, attacker.duel.center, C.arenaTile) == attacker.homeColor then
		multiplier += C.sameColorBonus
	end
	local flatBonus = 0
	if t < attacker.markUntil then
		flatBonus = attacker.kit.skills.R.markBonus :: number
		attacker.markUntil = 0
	end

	local reductions = {}
	if t < target.decreeUntil then
		table.insert(reductions, target.kit.skills.G.reduction :: number)
	end
	local frontal = {}
	if t < target.shieldUntil then
		table.insert(frontal, target.kit.skills.R.reduction :: number)
	end

	local perfect = target.blocking and target.perfectArmed and (t - target.blockStartedAt) <= C.perfectWindow
	local result = CombatMath.resolveHit({
		damage = opts.damage,
		multiplier = multiplier,
		flat = flatBonus,
		pierce = opts.pierce,
		guardBreak = opts.guardBreak,
		fromFront = CombatMath.isFront(tPos, lookOf(target), aPos),
	}, {
		blocking = target.blocking,
		perfectBlock = perfect,
		blockedHits = target.blockedHits,
		guardBreakAt = if target.kit.passive == "Fortified" then C.fortifiedGuardBreakHits else C.guardBreakHits,
		blockReduction = C.blockReduction,
		hp = target.hp,
		maxHp = target.maxHp,
		inCheck = target.kit.passive == "InCheck",
		inCheckThreshold = C.inCheckThreshold,
		inCheckReduction = C.inCheckReduction,
		reductions = reductions,
		frontalReductions = frontal,
	})

	local armored = t < target.armorUntil
	if result.outcome == "perfect" then
		target.perfectArmed = false
		stun(attacker, C.perfectStun)
	elseif result.outcome == "blocked" then
		target.blockedHits = result.blockedHits
		-- Blocked hits push back half as far; the Rook doesn't move at all (Fortified).
		if opts.knockback and target.kit.passive ~= "Fortified" and not armored then
			knockback(target, aPos, opts.knockback / 2)
		end
	else
		if result.outcome == "guardbreak" then
			stun(target, C.guardBreakStun)
		elseif not armored then
			stun(target, opts.stun or C.comboHitStun)
		end
		target.healUntil = 0 -- any real hit cancels Blessing
		if opts.knockback and not armored then
			knockback(target, aPos, opts.knockback)
		end
	end

	if result.damage > 0 then
		target.hp -= result.damage
		attacker.ult = CombatMath.ultGain(attacker.ult, result.damage, 0, C.ultPerDamageDealt, C.ultPerDamageTaken, C.ultMax)
		target.ult = CombatMath.ultGain(target.ult, 0, result.damage, C.ultPerDamageDealt, C.ultPerDamageTaken, C.ultMax)
	end
	publish(attacker)
	publish(target)
	Remotes.CombatFeedback:FireAllClients(attacker.player.UserId, target.player.UserId, opts.skillName or "Light", result.damage, result.outcome)
	endIfKO(target)
	return result.outcome
end

strikeCounter = function(user: Fighter, attacker: Fighter)
	local skill = user.counterSkill
	if not skill then
		return
	end
	user.counterSkill = nil
	user.busyUntil = now()
	local aPos = posOf(attacker)
	if not aPos then
		return
	end
	if skill.teleportBehind then
		moveTo(user, aPos - lookOf(attacker) * 4)
	end
	face(user, aPos)
	local stunTime = skill.stun :: number
	hit(user, attacker, {
		damage = skill.damage :: number,
		stun = if stunTime > 0 then stunTime else nil,
		isSkill = true,
		noCounter = true,
		skillName = skill.name,
	})
end

-- Opponent position if they are within `radius` of `point`.
local function opponentNear(f: Fighter, point: Vector3, radius: number): Fighter?
	local o = f.opponent
	local p = if o then posOf(o) else nil
	if o and p and CombatMath.flatDistance(p, point) <= radius then
		return o
	end
	return nil
end

local function opponentOnLine(f: Fighter, a: Vector3, b: Vector3, width: number): Fighter?
	local o = f.opponent
	local p = if o then posOf(o) else nil
	if o and p and CombatMath.segmentDistance(p, a, b) <= width then
		return o
	end
	return nil
end

local function opponentInFront(f: Fighter, range: number): Fighter?
	local o = f.opponent
	local p, me = if o then posOf(o) else nil, posOf(f)
	if not o or not p or not me then
		return nil
	end
	if CombatMath.flatDistance(p, me) > range then
		return nil
	end
	local d = Vector3.new(p.X - me.X, 0, p.Z - me.Z)
	if d.Magnitude < 1 or d.Unit:Dot(lookOf(f)) > 0.3 then
		return o
	end
	return nil
end

-- Skill handlers -------------------------------------------------------------------------
type Handler = (f: Fighter, skill: Skill, arg: any) -> ()
local handlers: { [string]: Handler } = {}

handlers.Lunge = function(f, skill)
	local start = posOf(f)
	if not start then
		return
	end
	if skill.armor then
		f.armorUntil = now() + 0.35
	end
	local finish = moveTo(f, start + lookOf(f) * (skill.distance :: number))
	f.busyUntil = now() + 0.3
	local o = opponentOnLine(f, start, finish, skill.width :: number)
	if o then
		hit(f, o, { damage = skill.damage :: number, knockback = skill.knockback, isSkill = true, skillName = skill.name })
	end
end

handlers.Crossfire = function(f, skill)
	local me = posOf(f)
	if not me then
		return
	end
	local point = me + lookOf(f) * (skill.distance :: number)
	f.busyUntil = now() + 0.4
	task.spawn(function()
		for _ = 1, skill.hits :: number do
			task.wait(0.1)
			local o = opponentNear(f, point, skill.radius :: number)
			if o and not lineBlocked(f.duel, me, point) then
				hit(f, o, { damage = skill.damage :: number, stun = 0.2, isSkill = true, skillName = skill.name })
			end
		end
	end)
end

handlers.Slam = function(f, skill)
	local me = posOf(f)
	if not me then
		return
	end
	f.busyUntil = now() + 0.5
	local o = opponentNear(f, me, skill.radius :: number)
	if o then
		hit(f, o, { damage = skill.damage :: number, stun = skill.stun, knockback = skill.knockback, isSkill = true, skillName = skill.name })
	end
end

handlers.Counter = function(f, skill)
	local window = skill.window :: number
	f.counterUntil = now() + window
	f.counterSkill = skill
	f.busyUntil = now() + window
end

handlers.Checkmate = function(f, skill)
	local o = f.opponent
	local me, p = posOf(f), if o then posOf(o) else nil
	f.busyUntil = now() + (skill.freeze :: number) + 0.3
	if not o or not me or not p or CombatMath.flatDistance(me, p) > (skill.distance :: number) then
		return -- whiffed: out of reach
	end
	if now() < o.iframeUntil then
		return
	end
	o.stunUntil = math.max(o.stunUntil, now() + (skill.freeze :: number))
	o.blocking = false
	task.delay(skill.freeze :: number, function()
		hit(f, o, { damage = skill.damage :: number, pierce = true, isSkill = true, skillName = skill.name })
	end)
end

handlers.Wall = function(f, skill)
	local root = rootOf(f)
	if not root then
		return
	end
	local look = lookOf(f)
	local center = root.Position + look * (skill.ahead :: number)
	local floorY = f.duel.center.Y
	local height = skill.height :: number
	local wall = Instance.new("Part")
	wall.Name = "TowerWall"
	wall.Anchored = true
	wall.CanCollide = true
	wall.Material = Enum.Material.Cobblestone
	wall.Size = Vector3.new(skill.width :: number, height, 2)
	local base = Vector3.new(center.X, floorY + height / 2, center.Z)
	wall.CFrame = CFrame.lookAt(base, base + look)
	wall.Parent = f.duel.walls
	Debris:AddItem(wall, skill.duration :: number)
	f.busyUntil = now() + 0.3
end

handlers.Windup = function(f, skill)
	local started = now()
	local windup = skill.windup :: number
	f.busyUntil = started + windup + 0.2
	task.delay(windup, function()
		if not f.duel.active or f.stunUntil > started then
			return -- interrupted
		end
		local o = opponentInFront(f, skill.range :: number)
		if o then
			hit(f, o, { damage = skill.damage :: number, guardBreak = skill.guardBreak, isSkill = true, skillName = skill.name })
		end
	end)
end

handlers.SiegeLine = function(f, skill)
	local me = posOf(f)
	if not me then
		return
	end
	local look = lookOf(f)
	f.busyUntil = now() + 0.4
	task.spawn(function()
		for i = 1, skill.hits :: number do
			task.wait(skill.interval :: number)
			if not f.duel.active then
				return
			end
			local point = me + look * (skill.spacing :: number) * i
			local o = opponentNear(f, point, skill.radius :: number)
			if o then
				hit(f, o, { damage = skill.damage :: number, isSkill = true, skillName = skill.name })
			end
		end
	end)
end

handlers.LLeap = function(f, skill, side)
	local root = rootOf(f)
	if not root then
		return
	end
	local sign = if side == "L" then -1 else 1
	local right = flat(root.CFrame.RightVector)
	local dest = root.Position + lookOf(f) * (skill.forward :: number) + right * sign * (skill.side :: number)
	local landed = moveTo(f, dest, true)
	f.busyUntil = now() + 0.3
	local o = opponentNear(f, landed, skill.radius :: number)
	if o then
		hit(f, o, { damage = skill.damage :: number, isSkill = true, skillName = skill.name })
	end
end

handlers.Fork = function(f, skill)
	f.busyUntil = now() + 0.6
	local o = opponentInFront(f, skill.range :: number)
	local first = if o then hit(f, o, { damage = skill.damage :: number, isSkill = true, skillName = skill.name }) else nil
	task.delay(0.25, function()
		local o2 = opponentInFront(f, skill.range :: number)
		local second = if o2 then hit(f, o2, { damage = skill.damage :: number, isSkill = true, skillName = skill.name }) else nil
		if first and second and first ~= "perfect" and second ~= "perfect" then
			f.markUntil = now() + (skill.markDuration :: number)
		end
	end)
end

handlers.Gallop = function(f, skill)
	f.gallopUntil = now() + (skill.duration :: number)
	f.gallopReady = true
end

handlers.HoppingStorm = function(f, skill)
	f.busyUntil = now() + (skill.hits :: number) * (skill.interval :: number) + 0.2
	f.armorUntil = f.busyUntil
	task.spawn(function()
		for _ = 1, skill.hits :: number do
			task.wait(skill.interval :: number)
			local o = f.opponent
			local p = if o then posOf(o) else nil
			if not f.duel.active or not o or not p then
				return
			end
			local offset = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 6
			local landed = moveTo(f, p + offset, true)
			face(f, p)
			if CombatMath.flatDistance(landed, p) <= (skill.radius :: number) then
				hit(f, o, { damage = skill.damage :: number, isSkill = true, skillName = skill.name })
			end
		end
	end)
end

handlers.Beam = function(f, skill)
	local me = posOf(f)
	if not me then
		return
	end
	local finish = me + lookOf(f) * (skill.distance :: number)
	f.busyUntil = now() + 0.35
	local o = opponentOnLine(f, me, finish, skill.width :: number)
	local p = if o then posOf(o) else nil
	if o and p and not lineBlocked(f.duel, me, p) then
		hit(f, o, { damage = skill.damage :: number, isSkill = true, skillName = skill.name })
	end
end

handlers.Seal = function(f, skill)
	local me = posOf(f)
	if not me then
		return
	end
	local point = CombatMath.clampToArena(me + lookOf(f) * (skill.ahead :: number), f.duel.center, f.duel.half)
	f.busyUntil = now() + 0.3
	task.delay(skill.delay :: number, function()
		local o = opponentNear(f, point, skill.radius :: number)
		if o and f.duel.active then
			local outcome = hit(f, o, { damage = skill.damage :: number, isSkill = true, skillName = skill.name })
			if outcome and outcome ~= "perfect" then
				o.slowAmount = skill.slow :: number
				o.slowUntil = now() + (skill.slowDuration :: number)
			end
		end
	end)
end

handlers.Heal = function(f, skill)
	local duration = skill.duration :: number
	f.healUntil = now() + duration
	local ticks = 6
	task.spawn(function()
		for _ = 1, ticks do
			task.wait(duration / ticks)
			if not f.duel.active or f.healUntil == 0 then
				return -- cancelled by a hit or stun
			end
			f.hp = math.min(f.maxHp, f.hp + (skill.heal :: number) / ticks)
			publish(f)
		end
	end)
end

handlers.LongDiagonal = function(f, skill)
	local duel = f.duel
	f.busyUntil = now() + 0.5
	task.spawn(function()
		local ticks = skill.ticks :: number
		for i = 1, ticks do
			task.wait(skill.interval :: number)
			if not duel.active then
				return
			end
			-- two beams in an X through the arena center, sweeping a quarter turn
			local angle = math.rad(45) + (i - 1) / math.max(1, ticks - 1) * math.rad(90)
			for _, a in { angle, angle + math.rad(90) } do
				local dir = Vector3.new(math.cos(a), 0, math.sin(a))
				local reach = duel.half * 1.5
				local o = opponentOnLine(f, duel.center - dir * reach, duel.center + dir * reach, skill.width :: number)
				if o then
					hit(f, o, { damage = skill.damage :: number, stun = 0.1, isSkill = true, skillName = skill.name })
					break
				end
			end
		end
	end)
end

handlers.Step = function(f, skill, dir)
	local me = posOf(f)
	if not me then
		return
	end
	local d = if typeof(dir) == "Vector3" then flat(dir) else -lookOf(f)
	moveTo(f, me + d * (skill.distance :: number))
	f.iframeUntil = now() + (skill.iframes :: number)
end

handlers.Decree = function(f, skill)
	f.decreeUntil = now() + (skill.duration :: number)
end

handlers.Shield = function(f, skill)
	f.shieldUntil = now() + (skill.duration :: number)
end

handlers.PassingStrike = function(f, skill)
	local o = f.opponent
	local me, p = posOf(f), if o then posOf(o) else nil
	if not me then
		return
	end
	local distance = skill.distance :: number
	-- Cut past the opponent when they are in reach, otherwise straight ahead.
	local dir = if p and CombatMath.flatDistance(me, p) <= distance then flat(p - me) else lookOf(f)
	local finish = moveTo(f, me + dir * distance)
	if p then
		face(f, p)
	end
	f.busyUntil = now() + 0.3
	local target = opponentOnLine(f, me, finish, skill.width :: number)
	if target then
		hit(f, target, { damage = skill.damage :: number, pierce = true, isSkill = true, skillName = skill.name })
	end
end

handlers.Promotion = function(f, skill)
	f.promotedUntil = now() + (skill.duration :: number)
end

-- Inputs ----------------------------------------------------------------------------------
local function onM1(f: Fighter)
	local t = now()
	if not canAct(f, t) or f.blocking or t < f.nextSwingAt then
		return
	end
	if t - f.lastSwingAt > C.comboReset then
		f.comboIndex = 0
	end
	f.comboIndex += 1
	f.lastSwingAt = t
	local idx = f.comboIndex
	local opts: HitOptions = { damage = f.kit.combo[idx] or f.kit.combo[1] }
	if idx >= #f.kit.combo then
		opts.knockback = C.finisherKnockback
		f.comboIndex = 0
		f.nextSwingAt = t + C.comboEndLag
	else
		f.nextSwingAt = t + C.comboSwing
	end
	if f.gallopReady and t < f.gallopUntil then
		local g = f.kit.skills.T
		f.gallopReady = false
		opts.damage = g.damage :: number
		opts.guardBreak = true
		opts.isSkill = true
		opts.skillName = g.name
	end
	local o = opponentInFront(f, C.comboRange)
	if o then
		local outcome = hit(f, o, opts)
		if outcome and outcome ~= "perfect" and t < f.decreeUntil then
			f.hp = math.min(f.maxHp, f.hp + (f.kit.skills.G.healPerHit :: number))
			publish(f)
		end
	end
end

local function onBlockStart(f: Fighter)
	local t = now()
	if not canAct(f, t) or f.blocking then
		return
	end
	f.blocking = true
	f.blockStartedAt = t
	f.blockedHits = 0
	f.perfectArmed = t >= f.perfectReadyAt
	if f.perfectArmed then
		f.perfectReadyAt = t + C.perfectCooldown
	end
end

local function onBlockEnd(f: Fighter)
	f.blocking = false
	f.blockedHits = 0
end

local function onDash(f: Fighter, dir: any)
	local t = now()
	if not canAct(f, t) or t < (f.ready.Dash or 0) then
		return
	end
	local me = posOf(f)
	if not me then
		return
	end
	local d = if typeof(dir) == "Vector3" and dir.Magnitude > 0.1 then flat(dir) else lookOf(f)
	local distance = C.dashDistance
	if f.kit.passive == "OpeningPush" and not f.usedFirstDash then
		distance *= 2
	end
	f.usedFirstDash = true
	f.blocking = false
	moveTo(f, me + d * distance, f.kit.passive == "Leaper")
	f.iframeUntil = t + C.dashIframes
	f.ready.Dash = t + f.kit.dashCooldown
	publish(f)
end

local function skillFor(f: Fighter, key: string): Skill?
	local t = now()
	if key == "E" and t < f.promotedUntil then
		return PieceKits.PromotedLance
	end
	local skill = f.kit.skills[key]
	if skill and skill.enPassantOnly and not f.enPassant then
		return nil
	end
	return skill
end

local function onSkill(f: Fighter, key: any, arg: any)
	if typeof(key) ~= "string" then
		return
	end
	local t = now()
	if not canAct(f, t) or f.blocking then
		return
	end
	local skill = skillFor(f, key)
	if not skill then
		return
	end
	if key == "G" then
		if f.ult < C.ultMax then
			return
		end
		f.ult = 0
	elseif skill.charges then
		if f.charges <= 0 then
			return
		end
		f.charges -= 1
		local cd = skill.cooldown :: number
		f.ready[key] = if f.charges > 0 then t else math.max(f.ready[key] or 0, t + cd)
		task.delay(cd, function()
			local max = skill.charges :: number
			f.charges = math.min(max, f.charges + 1)
			if f.duel.active then
				publish(f)
			end
		end)
	else
		if t < (f.ready[key] or 0) then
			return
		end
		f.ready[key] = t + (skill.cooldown :: number)
	end
	local handler = handlers[skill.handler]
	if handler then
		handler(f, skill, arg)
	end
	publish(f)
end

local VALID_ACTIONS = { M1 = true, BlockStart = true, BlockEnd = true, Dash = true, Skill = true }

local function onInput(player: Player, action: any, a1: any, a2: any)
	if typeof(action) ~= "string" or not VALID_ACTIONS[action] then
		return
	end
	-- simple rate limit: 25 inputs per second
	local t = os.clock()
	local budget = inputBudget[player]
	if not budget or t - budget.windowStart > 1 then
		budget = { count = 0, windowStart = t }
		inputBudget[player] = budget
	end
	budget.count += 1
	if budget.count > 25 then
		return
	end
	local f = fighters[player]
	if not f or not f.duel.active then
		return
	end
	-- vectors from the client must be finite
	if typeof(a1) == "Vector3" and (a1.X ~= a1.X or a1.Z ~= a1.Z or a1.Magnitude > 1e4) then
		a1 = nil
	end
	if typeof(a2) == "Vector3" and (a2.X ~= a2.X or a2.Z ~= a2.Z or a2.Magnitude > 1e4) then
		a2 = nil
	end
	if action == "M1" then
		onM1(f)
	elseif action == "BlockStart" then
		onBlockStart(f)
	elseif action == "BlockEnd" then
		onBlockEnd(f)
	elseif action == "Dash" then
		onDash(f, a1)
	elseif action == "Skill" then
		onSkill(f, a1, a2)
	end
end

-- Duel lifecycle -------------------------------------------------------------------------
local function newFighter(player: Player, kind: string, hp: number, enPassant: boolean, duel: Duel): Fighter
	local kit = PieceKits.Kits[kind] or PieceKits.Kits.P
	local f: Fighter = {
		player = player,
		kind = kind,
		kit = kit,
		enPassant = enPassant,
		duel = duel,
		opponent = nil,
		hp = math.clamp(hp, 1, kit.maxHp),
		maxHp = kit.maxHp,
		ult = 0, -- resets every duel
		ready = { E = 0, R = 0, T = 0, Y = 0, G = 0, Dash = 0 },
		charges = (kit.skills.E.charges :: number?) or 0,
		stunUntil = 0,
		busyUntil = 0,
		armorUntil = 0,
		iframeUntil = 0,
		blocking = false,
		blockStartedAt = 0,
		perfectArmed = false,
		perfectReadyAt = 0,
		blockedHits = 0,
		comboIndex = 0,
		lastSwingAt = 0,
		nextSwingAt = 0,
		counterUntil = 0,
		counterSkill = nil,
		shieldUntil = 0,
		decreeUntil = 0,
		promotedUntil = 0,
		gallopUntil = 0,
		gallopReady = false,
		slowUntil = 0,
		slowAmount = 0,
		healUntil = 0,
		markUntil = 0,
		usedFirstDash = false,
		homeColor = 0,
	}
	return f
end

local function updateMovement(f: Fighter, t: number)
	local hum = humanoidOf(f)
	if not hum then
		return
	end
	local speed = C.walkSpeed
	if isStunned(f, t) then
		speed = 0
	else
		if f.blocking then
			speed *= C.blockSpeed
		end
		if t < f.healUntil then
			speed *= f.kit.skills.T.speed :: number
		end
		if t < f.gallopUntil then
			speed *= f.kit.skills.T.speed :: number
		end
		if t < f.slowUntil then
			speed *= 1 - f.slowAmount
		end
	end
	hum.WalkSpeed = speed
	hum.JumpHeight = if speed == 0 then 0 else 7.2
end

-- Starts combat between two players already standing in the arena. `onKO(loser)` fires once
-- when someone's duel HP reaches 0.
function CombatService.startDuel(attacker: Player, defender: Player, setup: DuelSetup, onKO: (Player) -> ()): Duel
	nextDuelId += 1
	local walls = Instance.new("Folder")
	walls.Name = "DuelWalls_" .. nextDuelId
	walls.Parent = Workspace
	local duel: Duel = {
		id = nextDuelId,
		center = setup.center,
		half = setup.half,
		fighters = {},
		walls = walls,
		active = true,
		onKO = onKO,
		heartbeat = nil,
	}
	local a = newFighter(attacker, setup.attackerKind, setup.attackerHp, setup.enPassant and setup.attackerKind == "P", duel)
	local d = newFighter(defender, setup.defenderKind, setup.defenderHp, false, duel)
	a.opponent, d.opponent = d, a
	duel.fighters = { a, d }
	for _, f in duel.fighters do
		local p = posOf(f)
		if p then
			f.homeColor = CombatMath.tileColor(p, setup.center, C.arenaTile)
		end
		fighters[f.player] = f
		publish(f)
	end
	duel.heartbeat = RunService.Heartbeat:Connect(function()
		local t = now()
		for _, f in duel.fighters do
			updateMovement(f, t)
		end
	end)
	return duel
end

-- Stops combat and returns each fighter's remaining duel HP.
function CombatService.endDuel(duel: Duel): { [Player]: number }
	duel.active = false
	if duel.heartbeat then
		duel.heartbeat:Disconnect()
		duel.heartbeat = nil
	end
	duel.walls:Destroy()
	local out = {}
	for _, f in duel.fighters do
		out[f.player] = math.max(0, f.hp)
		if fighters[f.player] == f then
			fighters[f.player] = nil
		end
		clearAttributes(f.player)
		local hum = humanoidOf(f)
		if hum then
			hum.WalkSpeed = C.walkSpeed
			hum.JumpHeight = 7.2
		end
	end
	return out
end

function CombatService.init()
	Remotes.CombatInput.OnServerEvent:Connect(onInput)
	Players.PlayerRemoving:Connect(function(player)
		inputBudget[player] = nil
	end)
end

return CombatService
