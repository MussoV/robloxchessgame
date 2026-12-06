--!strict
-- Duel movesets, one kit per piece kind. Every number here comes from the design doc
-- "Chess Battles: Duel Movesets v1" and is a first-pass value to tune in playtests.
-- Strength order: queen > rook = knight = bishop > king > pawn.
--
-- Keys: E / R / T (queen also Y) are skills, G is the ultimate (needs a full meter).
-- `handler` names the function in CombatService that runs the skill.

export type Skill = {
	name: string,
	handler: string,
	damage: number?,
	cooldown: number?, -- nil for the ultimate (it uses the meter instead)
	[string]: any, -- skill-specific numbers (range, radius, stun, ...)
}

export type Kit = {
	name: string,
	tier: number,
	maxHp: number,
	combo: { number }, -- light combo damage per hit (4 hits)
	dashCooldown: number,
	skills: { [string]: Skill }, -- key -> skill
	passive: string,
}

local Kits: { [string]: Kit } = {}

Kits.Q = {
	name = "Sovereign",
	tier = 4,
	maxHp = 130,
	combo = { 3, 3, 3, 6 },
	dashCooldown = 1.5, -- passive Full Reach
	passive = "FullReach",
	skills = {
		E = { name = "Royal Lance", handler = "Lunge", damage = 14, cooldown = 8, distance = 30, width = 4, armor = true },
		R = { name = "Crossfire", handler = "Crossfire", damage = 6, hits = 4, cooldown = 10, distance = 18, radius = 5 },
		T = { name = "Dominion", handler = "Slam", damage = 16, cooldown = 14, radius = 12, stun = 1 },
		Y = { name = "Decree", handler = "Counter", damage = 18, cooldown = 16, window = 1, teleportBehind = true, stun = 0 },
		G = { name = "Checkmate", handler = "Checkmate", damage = 35, freeze = 0.5, distance = 30, width = 4 },
	},
}

Kits.R = {
	name = "Bastion",
	tier = 3,
	maxHp = 110,
	combo = { 3, 3, 3, 5 },
	dashCooldown = 2,
	passive = "Fortified", -- no knockback while blocking, guard breaks on the 6th blocked hit
	skills = {
		E = { name = "Rampart Charge", handler = "Lunge", damage = 12, cooldown = 9, distance = 30, width = 4, armor = true, knockback = 12 },
		R = { name = "Tower Wall", handler = "Wall", cooldown = 14, width = 10, height = 8, duration = 4, ahead = 5 },
		T = { name = "Castle Crush", handler = "Windup", damage = 18, cooldown = 12, windup = 0.9, range = 7, guardBreak = true },
		G = { name = "Siege Line", handler = "SiegeLine", damage = 10, hits = 3, spacing = 8, radius = 5, interval = 0.3 },
	},
}

Kits.N = {
	name = "Outrider",
	tier = 3,
	maxHp = 110,
	combo = { 3, 3, 3, 5 },
	dashCooldown = 2,
	passive = "Leaper", -- dash and leaps go over walls
	skills = {
		E = { name = "L-Leap", handler = "LLeap", damage = 10, cooldown = 6, charges = 2, forward = 16, side = 8, radius = 6 },
		R = { name = "Fork", handler = "Fork", damage = 8, cooldown = 10, range = 6, markBonus = 6, markDuration = 3 },
		T = { name = "Gallop", handler = "Gallop", damage = 14, cooldown = 13, duration = 3, speed = 1.6 },
		G = { name = "Hopping Storm", handler = "HoppingStorm", damage = 8, hits = 4, interval = 0.35, radius = 6 },
	},
}

Kits.B = {
	name = "Oracle",
	tier = 3,
	maxHp = 110,
	combo = { 3, 3, 3, 5 },
	dashCooldown = 2,
	passive = "SameColor", -- +10% skill damage while on his starting tile color
	skills = {
		E = { name = "Diagonal Ray", handler = "Beam", damage = 12, cooldown = 7, distance = 40, width = 3 },
		R = { name = "Cross Seal", handler = "Seal", damage = 14, cooldown = 11, ahead = 15, radius = 8, delay = 1, slow = 0.4, slowDuration = 1 },
		T = { name = "Blessing", handler = "Heal", cooldown = 18, heal = 15, duration = 3, speed = 0.5 },
		G = { name = "Long Diagonal", handler = "LongDiagonal", damage = 5, ticks = 6, interval = 0.5, width = 4 },
	},
}

Kits.K = {
	name = "Monarch",
	tier = 2,
	maxHp = 115,
	combo = { 3, 3, 3, 4 },
	dashCooldown = 2,
	passive = "InCheck", -- below 30% HP takes 15% less damage
	skills = {
		E = { name = "Royal Step", handler = "Step", cooldown = 4, distance = 8, iframes = 0.3 },
		R = { name = "Throne Guard", handler = "Counter", damage = 14, cooldown = 12, window = 1.2, teleportBehind = false, stun = 1 },
		T = { name = "Crown Shockwave", handler = "Slam", damage = 9, cooldown = 11, radius = 10, knockback = 10 },
		G = { name = "Royal Decree", handler = "Decree", duration = 5, reduction = 0.3, healPerHit = 3 },
	},
}

Kits.P = {
	name = "Footsoldier",
	tier = 1,
	maxHp = 85,
	combo = { 2, 3, 3, 4 },
	dashCooldown = 2,
	passive = "OpeningPush", -- first dash of the duel goes twice as far
	skills = {
		E = { name = "Spear Thrust", handler = "Lunge", damage = 10, cooldown = 6, distance = 12, width = 4 },
		R = { name = "Shield Advance", handler = "Shield", cooldown = 10, duration = 2, reduction = 0.5 },
		-- T only exists when the duel started with en passant (see CombatService).
		T = { name = "Passing Strike", handler = "PassingStrike", damage = 16, cooldown = 10, distance = 16, width = 5, enPassantOnly = true },
		G = { name = "Promotion", handler = "Promotion", duration = 8, damageBonus = 0.2 },
	},
}

-- While promoted, the pawn's E becomes the queen's Royal Lance.
local PromotedLance: Skill = Kits.Q.skills.E

-- Shared duel mechanics (doc section "How a duel works").
local Common = {
	comboHitStun = 0.35,
	comboSwing = 0.4, -- minimum time between light attacks
	comboReset = 1, -- combo resets after this long without a hit
	comboEndLag = 0.8, -- pause after the 4th hit
	comboRange = 6,
	finisherKnockback = 8,
	blockReduction = 0.8,
	blockSpeed = 0.5,
	perfectWindow = 0.2,
	perfectStun = 0.8,
	perfectCooldown = 3,
	guardBreakHits = 4,
	fortifiedGuardBreakHits = 6,
	guardBreakStun = 1.2,
	dashDistance = 14,
	dashIframes = 0.15,
	ultMax = 100,
	ultPerDamageDealt = 1,
	ultPerDamageTaken = 0.5,
	walkSpeed = 16,
	inCheckThreshold = 0.3,
	inCheckReduction = 0.15,
	sameColorBonus = 0.1,
	arenaTile = 8, -- studs per checkered arena tile (Bishop's Same Color passive)
	winnerHealShare = 0.5, -- winner heals this share of the HP lost in the duel
}

return {
	Kits = Kits,
	Common = Common,
	PromotedLance = PromotedLance,
}
