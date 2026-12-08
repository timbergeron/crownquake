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
| `cq_menustart` | `0` | Preselects a start-menu entry (`1`-`2` single player, `3`-`4` two player). |

Computer opponent. `bot` picks which seats it plays; the other cvars tune its
search and apply to both seats:

| cvar | default | effect |
| --- | --- | --- |
| `bot` | `0` | `1` computer plays seat 1 (chess black / checkers red), `2` seat 2 (chess white / checkers black), `3` both seats. |
| `botdelay` | `0.5` | Seconds the computer pauses before replying, clamped to `0`-`5`. |

Chess search:

| cvar | default | effect |
| --- | --- | --- |
| `chessbotlevel` | `3` | Strength `1`-`5`; drives search depth, work budget and quiescence. |
| `botdepth` | - | Legacy alias for `chessbotlevel`, used only when that is unset. |
| `botwork` | per level | Node budget per move, clamped to `100`-`12000`. Overrides the level's budget. |
| `botqdepth` | per level | Quiescence depth, clamped to `0`-`4`. Overrides the level's depth. |
| `botbatch` | `4` | Search batches per server frame, clamped to `1`-`24`. Higher is faster but less responsive. |

Checkers search:

| cvar | default | effect |
| --- | --- | --- |
| `checkersbotdepth` | `3` | Search depth `1`-`5`. |
| `checkersbotwork` | per depth | Node budget per move, clamped to `100`-`5000`. |
| `botqdepth` | per depth | Quiescence depth, shared with the chess engine. |

Diagnostics:

| cvar | default | effect |
| --- | --- | --- |
| `botdebug` | `0` | `1` prints the chosen move, score, depth and node count each turn. |
| `cq_debug` | `0` | `1` prints board setup and menu tracing. |
| `chessperft` | `0` | Depth `1`-`3`; runs a move-path count over the current position and prints the total. |
| `chessperftwork` | `500` | Perft node budget per frame, clamped to `500`-`5000`. |
| `chessperft_expected` | per depth | Expected perft total; the run reports pass or fail against it. From the standard opening position the defaults are 20, 400 and 8902. |

`chessperft` is the correctness oracle for the chess move generator: any change to
move generation or legality should leave those three counts exact.
