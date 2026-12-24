                  -----------------------------
                         C R O W N Q U A K E
                  -----------------------------

INTRODUCTION

  crownquake is a source-maintained continuation of QUESS 1.34, the
  Quake chess mod originally by the IMPACT TEAM with v1.34a work by
  Ralgha.

  The original chess game remains playable. crownquake also adds a
  checkers mode that uses the same 8x8 board maps and Quake monster
  presentation.

INSTALLATION

  Put this directory under your Quake directory as "crownquake".
  The expected launch directory is:

    quake/crownquake

QUICK START

  Chess, single-PC alternating turns:

    quake -game crownquake +teamplay 0

  Checkers, single-PC alternating turns:

    quake -game crownquake +teamplay 0 +checkers 1

  Chess is the default. The first active player also gets an on-screen
  New Game menu for choosing Chess or Checkers, and whether to play the
  computer, another person on the same PC, or another person over a
  network. Set the "checkers" cvar
  before the match starts to choose the default before that menu is used.

  The computer plays at seven levels, picked from the menu: Novice, Easy,
  Normal, Hard, Expert, Master and Grandmaster. The top level thinks for
  a few seconds before it moves.

  Turns are untimed when "timelimit" is 0 or omitted. Set timelimit to a
  positive number of seconds to use a per-turn clock, for example:

    quake -game crownquake +teamplay 0 +checkers 1 +timelimit 60

CONTROLS

    Normal Quake controls are used for looking around.
    W A S D     - move around
    RMB         - move up
    Shift       - change movement speed while held
    LMB/Space   - select a piece or move it
    C           - toggle camera between flying and walking
    M           - save current camera marker
    1-8         - go to camera marker
    H           - on-screen help
    F2          - game menu, resign, rematch, or new game
    F1          - display the board in text

CHESS MODE

  Chess mode follows the original QUESS rules and presentation. Pieces
  keep their internal chess_* classnames so existing QUESS board maps
  remain compatible.

CHECKERS MODE

  Checkers mode is standard American checkers:

    - 12 men per side spawn on dark squares.
    - Men move one diagonal square forward.
    - Men capture by jumping a forward diagonal enemy to an empty square.
    - Kings move and capture one diagonal square in any direction.
    - Captures are mandatory.
    - Multi-jumps continue with the same piece until no jump remains.
    - Passing is disabled.
    - Men are crowned when they reach the far rank.
    - A side loses when it has no pieces or no legal moves.

ATTRIBUTION

  Original QUESS by the IMPACT TEAM.
  QUESS v1.34a modifications by Ralgha.
