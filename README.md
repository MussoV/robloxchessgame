# Chess Battles (Roblox)

Round-based game, up to 16 vs 16. Players wait in a lobby, get split into White and Black, and
each one becomes a chess piece on a big board. Moves follow normal chess rules. A capture does not
happen straight away: the two players fight a 1v1 duel and the winner keeps (or takes) the square.

## Layout (Rojo)

| Path | In Roblox | What it does |
| --- | --- | --- |
| `src/shared/Config.luau` | ReplicatedStorage.Shared | All tunables (team size, timers, fill order, duel tiers) |
| `src/shared/ChessRules.luau` | ReplicatedStorage.Shared | Pure chess rules: moves, check, castling, en passant, promotion, game status |
| `src/shared/TeamFill.luau` | ReplicatedStorage.Shared | Splits players into teams, assigns pieces by fill priority |
| `src/shared/MoveRotation.luau` | ReplicatedStorage.Shared | Per-team rule: everyone moves once before anyone moves again |
| `src/shared/PieceKits.luau` | ReplicatedStorage.Shared | Duel moveset per piece: HP, combo, skills, cooldowns, damage (all tunables) |
| `src/shared/CombatMath.luau` | ReplicatedStorage.Shared | Pure duel math: block, perfect block, guard break, reductions, ultimate meter, carried damage |
| `src/shared/Remotes.luau` | ReplicatedStorage.Shared | Creates / finds every RemoteEvent and RemoteFunction |
| `src/server/Services/RoundService.luau` | ServerScriptService.Server | Lobby -> intermission -> match -> results loop |
| `src/server/Services/BoardService.luau` | ServerScriptService.Server | Server-authoritative board, turn timer, move validation, duel hand-off |
| `src/server/Services/DuelService.luau` | ServerScriptService.Server | Duel arena (checkered), spawn points, winner, timeout, damage carried between duels |
| `src/server/Services/CombatService.luau` | ServerScriptService.Server | Server-authoritative combat: combo, block, dash, every skill and ultimate |
| `src/client/BoardClient.client.luau` | StarterPlayerScripts | HUD, lobby piece picker, legal-move highlights, click to move |
| `src/client/DuelClient.client.luau` | StarterPlayerScripts | Duel controls and a text HUD (HP, ultimate, cooldowns) |
| `tests/RunAll.luau` | ServerStorage.Tests | Rules, team fill, rotation, combat math and kit tests |

## Running it

1. Install [Rojo](https://rojo.space), run `rojo serve`, connect from the Rojo plugin in Studio.
2. Start a local server with 2+ players (Test tab -> Clients and Servers).
3. Tests: in Edit mode, run `require(game.ServerStorage.Tests.RunAll)()` in the command bar.

## Rules as built (first version)

- **Teams:** shuffled, sizes differ by at most 1, max 16 per side, extra players spectate.
- **Fill priority:** a team of N gets the first N slots of `Config.FillOrder`: king, queen,
  rook a, rook h, knight b, knight g, bishop c, bishop f, then pawns e, d, f, c, g, b, h, a.
  Unfilled pieces are simply not on the board. Lobby piece picks are honoured only inside that
  set (with 3 players nobody can be a pawn).
- **Turns:** sides alternate. On your side's turn, any of your players may move their own piece;
  the first legal move counts. No move in 20 s and the turn passes.
- **Move rotation:** once you move, every teammate who can move must move before you can move
  again (A moves, then B and C, then A is free). Teammates whose piece has no legal move don't
  hold the team up. If your side's turn times out, your side's rotation resets.
- **Captures:** start a duel. Attacker wins: the move happens and the defender is out. Defender
  wins: the attacker is removed and the defender stays. Timeout counts as a defender win.
- **Game end:** checkmate, stalemate (draw), automatic draw when neither side has enough pieces to
  checkmate (for example only the two kings), a king lost in a duel, or one side has no players.
  Kings follow normal chess: they can't be captured (`Config.KingCanBeCaptured = false`).
- **Promotion:** automatic queen. **En passant** duels pass `enPassant = true` so the pawn kit can
  add its extra skill.
- **Leaving:** a leaver's piece stays on the board with nobody controlling it and can be captured
  without a duel.

## Duels

Movesets follow the design doc (queen > rook = knight = bishop > king > pawn). Controls: left
click light combo (4 hits), hold F block (tap just before a hit for a perfect block), Q dash,
E / R / T skills (queen also Y), G ultimate once the ultimate meter is full. The meter fills from
damage dealt and taken and resets every duel. A pawn that captured en passant also gets Passing
Strike on T. The duel winner heals half the HP the duel cost them and carries the rest into
their next duel this match. A king only duels when it attacks; losing that duel ends the round. All numbers live in
`PieceKits.luau`.
