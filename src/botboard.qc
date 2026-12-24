// The board both computer players search on.
//
// Reading an array at a variable index costs a call and a binary search in
// QuakeC, while reading an entity field is one instruction. So the 64 squares
// are entities linked to their neighbours, and the search keeps its position in
// fields of its own: it never touches a live piece's location, health or
// classname, and can stop between any two positions and go on next frame.

.entity sq_piece;	// what stands here in the position being searched
.entity sq_n;	// neighbours, world past the edge; north is up the ranks
.entity sq_s;
.entity sq_e;
.entity sq_w;
.entity sq_ne;
.entity sq_nw;
.entity sq_se;
.entity sq_sw;
.entity sq_k1;	// knight jumps
.entity sq_k2;
.entity sq_k3;
.entity sq_k4;
.entity sq_k5;
.entity sq_k6;
.entity sq_k7;
.entity sq_k8;
.float sq_x;
.float sq_y;
.float sq_loc;	// location code
.float sq_index;	// 0 to 63
.float sq_center;	// 0 in the corners to 6 in the middle
.float sq_key1;	// pseudo-random, below 2^13
.float sq_key2;

.entity at;	// piece: its square in the searched position, world if captured
.entity bot_king;	// side: its king
.float bot_dir;	// side: +1 for white, -1 for black

entity bot_square[64];

entity(float x, float y) BotSquareAt =
{
	if ((((x < 1) || (x > 8)) || ((y < 1) || (y > 8))))
		return (world);
	return (bot_square[((((x - 1) * 8) + y) - 1)]);
};

// Builds the squares the first time a computer needs them on this map.
void() BotInitSquares =
{
	local entity sq;
	local float i;
	local float x;
	local float y;
	local float seed;

	if ((bot_square[0] != world))
		return;
	seed = 1;
	i = 0;
	while ((i < 64))
	{
		sq = spawn();
		sq.classname = "bot_square";
		sq.sq_index = i;
		x = (floor((i / 8)) + 1);
		y = ((i - ((x - 1) * 8)) + 1);
		sq.sq_x = x;
		sq.sq_y = y;
		sq.sq_loc = ((x * 10) + y);
		sq.sq_center = (7 - (fabs((4.5 - x)) + fabs((4.5 - y))));
		// A full-period generator whose products stay exact in a float.
		seed = ((seed * 75) + 74);
		seed = (seed - (floor((seed / 65537)) * 65537));
		sq.sq_key1 = floor((seed / 8));
		seed = ((seed * 75) + 74);
		seed = (seed - (floor((seed / 65537)) * 65537));
		sq.sq_key2 = floor((seed / 8));
		bot_square[i] = sq;
		i = (i + 1);
	}
	i = 0;
	while ((i < 64))
	{
		sq = bot_square[i];
		x = sq.sq_x;
		y = sq.sq_y;
		sq.sq_n = BotSquareAt(x, (y + 1));
		sq.sq_s = BotSquareAt(x, (y - 1));
		sq.sq_e = BotSquareAt((x + 1), y);
		sq.sq_w = BotSquareAt((x - 1), y);
		sq.sq_ne = BotSquareAt((x + 1), (y + 1));
		sq.sq_nw = BotSquareAt((x - 1), (y + 1));
		sq.sq_se = BotSquareAt((x + 1), (y - 1));
		sq.sq_sw = BotSquareAt((x - 1), (y - 1));
		sq.sq_k1 = BotSquareAt((x + 2), (y + 1));
		sq.sq_k2 = BotSquareAt((x + 2), (y - 1));
		sq.sq_k3 = BotSquareAt((x - 2), (y + 1));
		sq.sq_k4 = BotSquareAt((x - 2), (y - 1));
		sq.sq_k5 = BotSquareAt((x + 1), (y + 2));
		sq.sq_k6 = BotSquareAt((x + 1), (y - 2));
		sq.sq_k7 = BotSquareAt((x - 1), (y + 2));
		sq.sq_k8 = BotSquareAt((x - 1), (y - 2));
		i = (i + 1);
	}
};

// Puts one side's live pieces on the squares.
void(entity side) BotPlaceSide =
{
	local entity piece;
	local entity sq;

	if ((side == world))
		return;
	side.bot_king = world;
	side.bot_dir = -1;
	if ((side.chess_team == "white"))
		side.bot_dir = 1;
	piece = side.piece_first;
	while (piece)
	{
		sq = BotSquareAt(GetX(piece.location), GetY(piece.location));
		piece.at = sq;
		if (sq)
			sq.sq_piece = piece;
		piece = piece.piece_next;
	}
};

// Copies the live position onto the squares.
void() BotPlacePieces =
{
	local entity sq;
	local float i;

	BotInitSquares();
	LinkLivePieces();
	i = 0;
	while ((i < 64))
	{
		sq = bot_square[i];
		sq.sq_piece = world;
		i = (i + 1);
	}
	BotPlaceSide(player1);
	BotPlaceSide(player2);
};

float BOT_MATE = 90000;
float BOT_INFINITY = 100000;
float BOT_MAX_PLY = 30;
float BOT_POSITIONS_PER_BATCH = 50;	// what one unit of botbatch buys

// History scores live on the destination square, one per piece type.
.float sq_hist1;
.float sq_hist2;
.float sq_hist3;
.float sq_hist4;
.float sq_hist5;
.float sq_hist6;

// One entity per ply holds everything the search knows about that position.
.entity n_prev;
.entity n_next;
.entity n_side;	// to move
.entity n_ep;	// square a pawn can be captured on en passant
.float n_ply;
.float n_depth;
.float n_alpha;
.float n_beta;
.float n_first_alpha;
.float n_check;
.float n_best;
.float n_best_move;
.float n_hash_move;
.float n_killer1;
.float n_killer2;
.float n_count;	// legal moves searched
.float n_quiets;	// quiet moves searched
.float n_stage;
.float n_list1;	// heads of the move lists still to try
.float n_list2;
.float n_list3;
.float n_list4;
.float n_stack;	// where this ply's moves start on the stack
.float n_quiet_ok;	// FALSE when quiet moves cannot matter here
.float n_null;	// reached by passing
.float n_reversible;	// plies since a capture or pawn move
.float n_static;	// material and placement, white less black
.float n_white_material;	// everything but pawns and kings
.float n_black_material;
.float n_key1;	// position key without side and en passant
.float n_key2;
.float n_pawn_key1;
.float n_pawn_key2;
.float n_hash1;	// the full key
.float n_hash2;
// The move being searched from this position, and how to take it back.
.float n_move;
.float n_move_quiet;
.float n_redo;	// how the reply is being searched, see ChessBotRunSearch
.entity n_piece;
.entity n_from;
.entity n_to;
.entity n_captured;
.entity n_captured_at;
.entity n_rook;
.entity n_rook_from;
.entity n_rook_to;
.float n_old_type;
.float n_old_moved;
.float n_old_code;
.float n_old_value;
.float n_old_material;

entity bot_node_root;
entity bot_node_now;	// where the search stopped

float BOT_STATE_ENTER = 0;
float BOT_STATE_NEXT = 1;
float BOT_STATE_LEAVE = 2;
float bot_state;
float bot_value;	// score of the position just finished, for its side to move

void() BotInitNodes =
{
	local entity node;
	local entity last;
	local float i;

	if ((bot_node_root != world))
		return;
	last = world;
	i = 0;
	while ((i <= BOT_MAX_PLY))
	{
		node = spawn();
		node.classname = "bot_node";
		node.n_ply = i;
		node.n_prev = last;
		if ((last != world))
			last.n_next = node;
		else
			bot_node_root = node;
		last = node;
		i = (i + 1);
	}
};

// How the reply now being searched was asked for, and so what to do next if it
// does better than expected.
float BOT_REDO_FULL = 0;	// open window, full depth: the score is final
float BOT_REDO_WINDOW = 1;	// null window: search again with an open one
float BOT_REDO_DEPTH = 2;	// null window, less depth: search again in full
float BOT_REDO_NULL = 3;	// a pass, to see whether the threat is empty

float bot_root_count;	// legal root moves, at the bottom of the stack
float bot_root_index;
float bot_root_best;	// stack index of this iteration's best move, 0 for none

// ---------------------------------------------------------------------------
// Moves. One float holds a move: origin and destination index and what a pawn
// promotes to. 0 means none. The stack adds the index of the next move of the
// same list above that, so a list costs one array access per move.
// ---------------------------------------------------------------------------
float BOT_MOVE_TO = 64;
float BOT_MOVE_LINK = 16384;
float BOT_MOVE_STACK_MAX = 1000;
float bot_move_stack[1000];
float bot_move_top;

#define BOT_PUSH(list, packed) \
	if ((bot_move_top < BOT_MOVE_STACK_MAX)) \
	{ \
		bot_move_stack[bot_move_top] = ((list * BOT_MOVE_LINK) + packed); \
		list = bot_move_top; \
		bot_move_top = (bot_move_top + 1); \
	}

// ---------------------------------------------------------------------------
// Transposition table: what earlier visits learned about a position. Direct
// mapped, and kept from turn to turn since what it says stays true.
// ---------------------------------------------------------------------------
float BOT_HASH_SIZE = 1021;
float BOT_HASH_EXACT = 1;
float BOT_HASH_LOWER = 2;
float BOT_HASH_UPPER = 3;
float bot_hash_key1[1021];
float bot_hash_key2[1021];
float bot_hash_move[1021];
float bot_hash_info[1021];	// score, depth and kind of bound in one float

float(float key) BotHashSlot =
{
	return ((key - (floor((key / BOT_HASH_SIZE)) * BOT_HASH_SIZE)));
};

// Mate scores count plies from the root; stored ones count from the position.
void(entity node, float score) BotStoreHash =
{
	local float slot;
	local float kind;
	local float depth;

	depth = node.n_depth;
	if ((depth > 18))
		depth = 18;
	kind = BOT_HASH_EXACT;
	if ((score <= node.n_first_alpha))
		kind = BOT_HASH_UPPER;
	else if ((score >= node.n_beta))
		kind = BOT_HASH_LOWER;
	if ((score > (BOT_MATE - 1000)))
		score = (score + node.n_ply);
	else if ((score < (1000 - BOT_MATE)))
		score = (score - node.n_ply);
	slot = BotHashSlot(node.n_hash1);
	bot_hash_key1[slot] = node.n_hash1;
	bot_hash_key2[slot] = node.n_hash2;
	bot_hash_move[slot] = node.n_best_move;
	bot_hash_info[slot] = ((((score + BOT_INFINITY) * 20) + depth) * 4) + kind;
};

// Looks a position up. Returns TRUE with the score in bot_value if it settles
// the node; otherwise it may still name the move to try first.
float(entity node) BotProbeHash =
{
	local float slot;
	local float info;
	local float kind;
	local float depth;
	local float score;

	node.n_hash_move = 0;
	slot = BotHashSlot(node.n_hash1);
	if ((bot_hash_key1[slot] != node.n_hash1))
		return (FALSE);
	if ((bot_hash_key2[slot] != node.n_hash2))
		return (FALSE);
	node.n_hash_move = bot_hash_move[slot];
	info = bot_hash_info[slot];
	score = floor((info / 80));
	info = (info - (score * 80));
	score = (score - BOT_INFINITY);
	depth = floor((info / 4));
	kind = (info - (depth * 4));
	if ((depth < node.n_depth))
		return (FALSE);
	// Only a null window may be settled here; the main line keeps its moves.
	if (((node.n_beta - node.n_alpha) > 1))
		return (FALSE);
	if ((score > (BOT_MATE - 1000)))
		score = (score - node.n_ply);
	else if ((score < (1000 - BOT_MATE)))
		score = (score + node.n_ply);
	if ((((kind == BOT_HASH_LOWER) && (score < node.n_beta)) || ((kind == BOT_HASH_UPPER) && (score > node.n_alpha))))
		return (FALSE);
	bot_value = score;
	return (TRUE);
};

// Forgets what ordered the moves of the last search.
void() BotClearOrdering =
{
	local entity node;
	local entity sq;
	local float i;

	node = bot_node_root;
	while (node)
	{
		node.n_killer1 = 0;
		node.n_killer2 = 0;
		node = node.n_next;
	}
	i = 0;
	while ((i < 64))
	{
		sq = bot_square[i];
		sq.sq_hist1 = 0;
		sq.sq_hist2 = 0;
		sq.sq_hist3 = 0;
		sq.sq_hist4 = 0;
		sq.sq_hist5 = 0;
		sq.sq_hist6 = 0;
		i = (i + 1);
	}
};

// Readies the root, whose depth the caller has set, for another iteration.
void() BotStartIteration =
{
	bot_node_root.n_alpha = (0 - BOT_INFINITY);
	bot_node_root.n_beta = BOT_INFINITY;
	bot_node_root.n_null = FALSE;
	bot_root_index = 1;
	bot_root_best = 0;
	bot_move_top = (bot_root_count + 1);
	bot_node_now = bot_node_root;
	bot_state = BOT_STATE_ENTER;
};

// Returns the best root move after moving it to the front for the next
// iteration, with the others kept in order behind it.
float() BotPromoteRootMove =
{
	local float move;
	local float index;

	index = bot_root_best;
	move = bot_move_stack[index];
	while ((index > 1))
	{
		bot_move_stack[index] = bot_move_stack[(index - 1)];
		index = (index - 1);
	}
	bot_move_stack[1] = move;
	return (move);
};

// How many positions to look at in one server frame.
float() BotBatchSize =
{
	local float batch;

	batch = floor(cvar("botbatch"));
	if ((batch <= 0))
		batch = 4;
	if ((batch > 24))
		batch = 24;
	return ((batch * BOT_POSITIONS_PER_BATCH));
};
