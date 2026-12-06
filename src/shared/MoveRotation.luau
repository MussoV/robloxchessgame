--!strict
-- Per-team move rotation: once a player has moved, every teammate who can move must move
-- before that player may move again. Example with A, B, C: A moves, then B and C must both
-- move before A is allowed again.
--
-- "Can move" = controls a piece that has at least one legal move right now. Teammates whose
-- pieces are stuck, uncontrolled or captured don't hold the team up. Pure module, no Roblox APIs.

local MoveRotation = {}

export type Rotation = { moved: { [string]: { [string]: boolean } } }

function MoveRotation.new(): Rotation
	return { moved = { White = {}, Black = {} } }
end

local function allMoved(rot: Rotation, color: string, candidates: { string }): boolean
	local moved = rot.moved[color]
	for _, id in candidates do
		if not moved[id] then
			return false
		end
	end
	return true
end

-- candidates: piece ids on this side that are controlled by a player and have a legal move.
function MoveRotation.canMove(rot: Rotation, color: string, pieceId: string, candidates: { string }): boolean
	return not rot.moved[color][pieceId] or allMoved(rot, color, candidates)
end

-- Call after a move is accepted (before applying it, with the same candidate list).
function MoveRotation.record(rot: Rotation, color: string, pieceId: string, candidates: { string })
	if allMoved(rot, color, candidates) then
		table.clear(rot.moved[color]) -- everyone had their go: new cycle starts with this move
	end
	rot.moved[color][pieceId] = true
end

function MoveRotation.reset(rot: Rotation, color: string)
	table.clear(rot.moved[color])
end

-- Pieces still waiting for their go this cycle (for the HUD).
function MoveRotation.hasMoved(rot: Rotation, color: string, pieceId: string): boolean
	return rot.moved[color][pieceId] == true
end

return MoveRotation
