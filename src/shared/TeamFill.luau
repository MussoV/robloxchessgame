--!strict
-- Pure team balancing and piece assignment. No Roblox APIs (players are passed as opaque keys).
--
-- 1. splitTeams: put up to 2 * maxPerTeam players into White/Black, sizes differ by at most 1.
-- 2. assignSlots: a team of N gets the first N slots of fillOrder (king, queen, rooks, knights,
--    bishops, then pawns). Inside that set, players who picked a piece type in the lobby get it
--    first come first served; everyone else fills what is left.

local TeamFill = {}

export type Teams<P> = { White: { P }, Black: { P }, Spectators: { P } }

-- `players` should already be in the order you want (e.g. shuffled, or join order).
function TeamFill.splitTeams<P>(players: { P }, maxPerTeam: number): Teams<P>
	local teams: Teams<P> = { White = {}, Black = {}, Spectators = {} }
	for i, p in players do
		if i > maxPerTeam * 2 then
			table.insert(teams.Spectators, p)
		elseif #teams.White <= #teams.Black then
			table.insert(teams.White, p)
		else
			table.insert(teams.Black, p)
		end
	end
	return teams
end

local function kindOf(slot: string): string
	return string.sub(slot, 1, 1)
end

-- preferences[player] = "K" | "Q" | "R" | "N" | "B" | "P" (optional)
-- Returns map player -> slot name (e.g. "R_a").
function TeamFill.assignSlots<P>(team: { P }, fillOrder: { string }, preferences: { [P]: string }?): { [P]: string }
	local result: { [P]: string } = {}
	local open: { string } = table.move(fillOrder, 1, math.min(#team, #fillOrder), 1, {})
	local taken: { [number]: boolean } = {}

	-- pass 1: honour preferences where the slot set has room
	if preferences then
		for _, p in team do
			local want = preferences[p]
			if want then
				for i, slot in open do
					if not taken[i] and kindOf(slot) == want then
						taken[i] = true
						result[p] = slot
						break
					end
				end
			end
		end
	end
	-- pass 2: everyone left gets the highest-priority open slot
	for _, p in team do
		if result[p] == nil then
			for i, slot in open do
				if not taken[i] then
					taken[i] = true
					result[p] = slot
					break
				end
			end
		end
	end
	return result
end

return TeamFill
