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

The output is id-format `progs.dat`, so any Quake engine will run it; nothing here
needs FTE extensions. The compiler writes `src/progs.dat`. For local play, copy or package that `progs.dat` into the crownquake game directory so it overrides the original progs in `pak0.pak`.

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

Chess search:

| cvar | default | effect |
| --- | --- | --- |
| `chessbotlevel` | `0` | Strength `1`-`5`; sets the search depth (1, 2, 2, 3, 3) and work budget. `0` uses `botdepth`. The menu sets this. |
| `botdepth` | `3` | Fallback for `chessbotlevel` and `checkersbotdepth` when they are `0`. |
| `botwork` | `0` | Work budget for each candidate move, clamped to `100`-`12000`; a searched position costs about 47. `0` uses the level's budget: 1200, 3200, 6500, 9000 or 12000. |
| `botqdepth` | `2` | How many plies of captures to follow past the search depth, clamped to `0`-`4`. Independent of the level. |
| `botbatch` | `4` | Candidate moves examined per server frame in the first, one-ply pass, clamped to `1`-`24`. Deeper passes always examine 2. |

Checkers search:

| cvar | default | effect |
| --- | --- | --- |
| `checkersbotdepth` | `0` | Search depth `1`-`5`. `0` uses `botdepth`. The menu sets this. |
| `checkersbotwork` | `0` | Work budget for the whole turn, clamped to `100`-`5000`. `0` uses the depth's budget: 300, 600, 900, 1300 or 1800. |
| `botqdepth` | `2` | Shared with chess, but clamped to `0`-`6` here. |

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
