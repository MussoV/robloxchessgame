--!strict
-- Tunables for Chess Battles. Values marked GUESS are placeholders to confirm.
local Config = {
	MaxPerTeam = 16,
	MinPlayersToStart = 2, -- GUESS: lets you test with 2 players (1v1 on the board)
	IntermissionSeconds = 20, -- GUESS
	TurnSeconds = 20, -- GUESS: if the team on move does nothing, the turn passes
	DuelTimeoutSeconds = 90, -- GUESS: if nobody wins in time, the defender keeps the square
	PostMatchSeconds = 10,

	-- true: kings can be attacked like any piece (the capture starts a duel; losing it ends the
	-- round), you may leave your king attackable, and there is no checkmate.
	-- false (chosen by Santiago): standard chess. A king can never be captured, the round ends on
	-- checkmate, and it is an automatic draw when neither side has enough pieces to checkmate.
	KingCanBeCaptured = false,

	SquareSize = 12, -- studs per board square
	BoardOrigin = Vector3.new(0, 50, 0), -- corner of square a1

	-- Team fill priority: the first N slots of this list are used for a team of N players.
	-- Order inside a piece type (which rook / which pawn first) is a GUESS.
	FillOrder = {
		"K", "Q",
		"R_a", "R_h",
		"N_b", "N_g",
		"B_c", "B_f",
		"P_e", "P_d", "P_f", "P_c", "P_g", "P_b", "P_h", "P_a",
	},

	-- Duel strength tiers (for the fighting system to read). Higher = stronger kit.
	DuelTier = { Q = 4, R = 3, N = 3, B = 3, K = 2, P = 1 },
}

return Config
