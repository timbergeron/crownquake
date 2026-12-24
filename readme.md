# crownquake

crownquake is a source-maintained continuation of QUESS 1.34, the Quake chess mod originally by the IMPACT TEAM with v1.34a work by Ralgha.

The mod keeps the original chess mode and adds a `checkers` cvar for standard American checkers on the same 8x8 board maps. Internal `chess_*` classnames are intentionally preserved so existing QUESS chessboard maps continue to load.

## Layout

- `src/` - QuakeC source and `progs.src`
- `pak0.pak` - original game data archive
- `readme.txt` - crownquake-facing game docs

## Build

`fteqcc` is the only build dependency. From the repo root:

```sh
fteqcc -src src
```

The output is id-format `progs.dat` and needs no FTE extensions. The computer
opponent can run over a million QuakeC statements in a server frame, so to play
against it use an engine whose runaway-loop limit is well above that, such as
QSS-M. Engines that still stop at 100000 end the game with a runaway loop error.

The compiler writes `src/progs.dat`. For local play, copy or package that `progs.dat` into the crownquake game directory so it overrides the original progs in `pak0.pak`.

## Launch

Place this directory under Quake as `crownquake`, then launch:

```text
quake -game crownquake +teamplay 0
```

Chess is the default mode. Enable checkers before the match starts:

```text
quake -game crownquake +teamplay 0 +checkers 1
```

Checkers uses 12 men per side on dark squares. Men move and capture forward diagonally, kings move and capture one square diagonally in either direction, captures are mandatory, multi-jumps continue with the same piece, passing is disabled, and a side loses when it has no pieces or no legal move.

Turns are untimed when `timelimit` is `0` or omitted. Set `timelimit` to a positive number of seconds to use a per-turn clock, for example `+timelimit 60`.

## Cvars

Game setup:

| cvar | default | effect |
| --- | --- | --- |
| `checkers` | `0` | `1` plays checkers instead of chess. Read once when the match starts. |
| `timelimit` | `0` | Per-turn clock in seconds; `0` leaves turns untimed. |
| `movehints` | `0` | `1` shows legal-move hints for the side to play. |
| `cq_menustart` | `0` | Internal: carries a start-menu choice across the map restart, then resets to `0`. |

Computer opponent. `bot` picks which seats it plays; the other cvars tune its
search and apply to both seats:

| cvar | default | effect |
| --- | --- | --- |
| `bot` | `0` | `1` computer plays seat 1 (chess black / checkers red), `2` seat 2 (chess white / checkers black), `3` both seats. |
| `botdelay` | `0.5` | Seconds the computer pauses before replying, up to `5`. `0` or less uses the default. |
| `botdepth` | `3` | Level for `chessbotlevel` and `checkersbotdepth` when they are `0`. |
| `botqdepth` | `-1` | How many plies of captures to follow past the search depth, clamped to `0`-`8`. Negative uses the level's: 6 in chess (1 for Novice), 8 in checkers. |
| `botbatch` | `4` | Speed of thought: every step is 50 more positions per server frame, clamped to `1`-`24`. Lower it if frames hitch, raise it for quicker replies. It does not change the strength. |

Chess search:

| cvar | default | effect |
| --- | --- | --- |
| `chessbotlevel` | `0` | Strength `1`-`7`, see below. `0` uses `botdepth`. The menu sets this. |
| `botwork` | `0` | Positions to look at in a turn, clamped to `100`-`200000`. `0` uses the level's. |

Checkers search:

| cvar | default | effect |
| --- | --- | --- |
| `checkersbotdepth` | `0` | Strength `1`-`7`, see below. `0` uses `botdepth`. The menu sets this. |
| `checkersbotwork` | `0` | Positions to look at in a turn, clamped to `100`-`200000`. `0` uses the level's. |

Each level looks a number of plies ahead, or as far as it gets before it has seen
its number of positions:

| level | menu | chess plies | chess positions | checkers plies | checkers positions |
| --- | --- | --- | --- | --- | --- |
| `1` | Novice | 1 | 1000 | 1 | 1000 |
| `2` | Easy | 1 | 1500 | 2 | 1500 |
| `3` | Normal | 2 | 3000 | 3 | 2000 |
| `4` | Hard | 3 | 6000 | 4 | 4000 |
| `5` | Expert | 4 | 12000 | 6 | 8000 |
| `6` | Master | 5 | 24000 | 9 | 16000 |
| `7` | Grandmaster | 8 | 48000 | 14 | 48000 |

Chess levels 1 to 3 and checkers level 1 also misjudge moves a little at random,
and chess levels 1 and 2 sometimes overlook that a piece can be taken back.
Grandmaster takes about 240 server frames when it uses all its positions, or
three to four seconds at 72 frames per second.

Diagnostics:

| cvar | default | effect |
| --- | --- | --- |
| `botdebug` | `0` | `1` prints search statistics each turn, such as completed depth and work used. |
| `cq_debug` | `0` | `1` prints board setup and menu tracing. |
| `chessperft` | `3` | Depth `1`-`3` of the move-path count that `impulse 243` runs on the current position. The same impulse cancels it. |
| `chessperftwork` | `2500` | Safety limit on the moves tested in any one position, clamped to `500`-`5000`. |
| `chessperft_expected` | `0` | Expected perft total; the run reports pass or fail against it. From the standard opening position the defaults are 20, 400 and 8902. |

`chessperft` is the correctness oracle for the chess move generator: any change to
move generation or legality should leave those three counts exact.
