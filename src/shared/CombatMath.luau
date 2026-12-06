--!strict
-- Pure duel math (no Instances), so it can be tested from the command bar.
-- CombatService gathers the state and calls these.

local CombatMath = {}

export type HitInput = {
	damage: number,
	multiplier: number?, -- added percentage, e.g. 0.2 for +20%
	flat: number?, -- added before the multiplier (Knight's Fork mark)
	pierce: boolean?, -- ignores block (Passing Strike)
	guardBreak: boolean?, -- breaks block on contact (Castle Crush, Gallop hoof)
	fromFront: boolean, -- attacker is in front of the defender
}

export type DefenderInput = {
	blocking: boolean,
	perfectBlock: boolean, -- blocking, inside the perfect window and perfect block ready
	blockedHits: number, -- hits blocked in a row so far
	guardBreakAt: number, -- blocked hits that break the guard (4, Rook 6)
	blockReduction: number, -- 0.8
	hp: number,
	maxHp: number,
	inCheck: boolean, -- King passive applies (checked against hp/maxHp here)
	inCheckThreshold: number,
	inCheckReduction: number,
	reductions: { number }?, -- from any side (Royal Decree 0.3)
	frontalReductions: { number }?, -- only from the front (Shield Advance 0.5)
}

export type Outcome = "hit" | "blocked" | "perfect" | "guardbreak"

export type HitResult = {
	damage: number,
	outcome: Outcome,
	blockedHits: number,
}

local function round1(n: number): number
	return math.floor(n * 10 + 0.5) / 10
end

function CombatMath.resolveHit(hit: HitInput, def: DefenderInput): HitResult
	local raw = (hit.damage + (hit.flat or 0)) * (1 + (hit.multiplier or 0))
	local outcome: Outcome = "hit"
	local blockedHits = 0

	if def.blocking and hit.fromFront and not hit.pierce then
		if def.perfectBlock then
			return { damage = 0, outcome = "perfect", blockedHits = 0 }
		end
		if hit.guardBreak then
			outcome = "guardbreak" -- full damage, block is broken
		else
			blockedHits = def.blockedHits + 1
			raw *= 1 - def.blockReduction
			outcome = if blockedHits >= def.guardBreakAt then "guardbreak" else "blocked"
		end
	end

	local mult = 1
	for _, r in def.reductions or {} do
		mult *= 1 - r
	end
	if hit.fromFront then
		for _, r in def.frontalReductions or {} do
			mult *= 1 - r
		end
	end
	if def.inCheck and def.hp < def.maxHp * def.inCheckThreshold then
		mult *= 1 - def.inCheckReduction
	end

	return { damage = round1(raw * mult), outcome = outcome, blockedHits = blockedHits }
end

function CombatMath.ultGain(current: number, dealt: number, taken: number, perDealt: number, perTaken: number, max: number): number
	return math.clamp(current + dealt * perDealt + taken * perTaken, 0, max)
end

-- HP a fighter starts a duel with, given the damage they carried from earlier duels.
function CombatMath.startingHp(maxHp: number, carried: number): number
	return math.max(1, maxHp - math.max(0, carried))
end

-- Damage the winner carries back to the board: they heal `share` of what this duel cost them.
function CombatMath.carryAfterWin(maxHp: number, startHp: number, endHp: number, share: number): number
	local lost = math.max(0, startHp - endHp)
	local newHp = math.min(maxHp, endHp + lost * share)
	return round1(math.max(0, maxHp - newHp))
end

-- Is `from` in front of someone at `pos` looking along `look`? (flat, ignores height)
function CombatMath.isFront(pos: Vector3, look: Vector3, from: Vector3): boolean
	local d = Vector3.new(from.X - pos.X, 0, from.Z - pos.Z)
	if d.Magnitude < 1e-3 then
		return true
	end
	local l = Vector3.new(look.X, 0, look.Z)
	if l.Magnitude < 1e-3 then
		return true
	end
	return d.Unit:Dot(l.Unit) > 0
end

-- Flat distance from point p to segment a-b.
function CombatMath.segmentDistance(p: Vector3, a: Vector3, b: Vector3): number
	local pa = Vector3.new(p.X - a.X, 0, p.Z - a.Z)
	local ba = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	local len2 = ba:Dot(ba)
	local t = if len2 > 0 then math.clamp(pa:Dot(ba) / len2, 0, 1) else 0
	return (pa - ba * t).Magnitude
end

function CombatMath.flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

-- Keeps a point inside a square arena of half-size `half` around `center` (flat).
function CombatMath.clampToArena(pos: Vector3, center: Vector3, half: number): Vector3
	return Vector3.new(
		math.clamp(pos.X, center.X - half, center.X + half),
		pos.Y,
		math.clamp(pos.Z, center.Z - half, center.Z + half)
	)
end

-- Checkered arena tile color (0 or 1) under a position.
function CombatMath.tileColor(pos: Vector3, center: Vector3, tile: number): number
	local fx = math.floor((pos.X - center.X) / tile)
	local fz = math.floor((pos.Z - center.Z) / tile)
	return (fx + fz) % 2
end

return CombatMath
