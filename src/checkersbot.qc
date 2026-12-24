// Checkers search. It works like the one in chessbot.qc: alpha-beta with its
// state kept per ply, on the squares of botboard.qc, spread over server frames.
// Two things differ. A side goes on moving while its piece can keep jumping, so
// the next ply may belong to the same side; and captures are mandatory, so a
// position with one to make is never scored as it stands.

.float ck_king;	// piece: king, as crowned in the search
.float n_same_side;	// this ply belongs to the side that made the last move
.entity n_forced;	// the piece that has to go on jumping

float checkers_qdepth;
float checkers_noise;
float checkers_bot_searching;
float checkers_bot_completed_depth;
float checkers_bot_checksum_before;
float checkers_bot_count_before;

float(entity piece) CheckersBotKeyCode =
{
	local float code;

	code = (3 + (piece.ck_king * 4));
	if ((piece.piece_dir < 0))
		code = (code + 2);
	return (code);
};

// A piece's worth and what its square adds.
float(float king, entity sq) CheckersBotSquareValue =
{
	local float x;
	local float y;

	x = sq.sq_x;
	y = sq.sq_y;
	if ((((x >= 3) && (x <= 6)) && ((y >= 3) && (y <= 6))))
	{
		if (king)
			return (183);
		return (103);
	}
	if ((((x == 1) || (x == 8)) || ((y == 1) || (y == 8))))
	{
		if (king)
			return (170);
		return (99);
	}
	if (king)
		return (175);
	return (100);
};

void(entity side) CheckersBotSumSide =
{
	local entity piece;
	local entity node;
	local entity sq;

	node = bot_node_root;
	piece = side.piece_first;
	while (piece)
	{
		sq = piece.at;
		if (sq)
		{
			piece.ck_king = (piece.isking != 0);
			piece.cs_code = CheckersBotKeyCode(piece);
			piece.cs_value = CheckersBotSquareValue(piece.ck_king, sq);
			node.n_static = (node.n_static + (piece.cs_value * side.bot_dir));
			node.n_key1 = (node.n_key1 + (piece.cs_code * sq.sq_key1));
			node.n_key2 = (node.n_key2 + (piece.cs_code * sq.sq_key2));
		}
		piece = piece.piece_next;
	}
};

// The offsets keep checkers positions apart from any chess ones in the table.
void(entity node) CheckersBotBuildHash =
{
	local float hash1;
	local float hash2;

	hash1 = (node.n_key1 + 3000017);
	hash2 = (node.n_key2 + 3000029);
	if ((node.n_side.bot_dir < 0))
	{
		hash1 = (hash1 + 100003);
		hash2 = (hash2 + 70001);
	}
	if (node.n_forced)
	{
		hash1 = (hash1 + (node.n_forced.at.sq_key1 * 29));
		hash2 = (hash2 + (node.n_forced.at.sq_key2 * 29));
	}
	node.n_hash1 = hash1;
	node.n_hash2 = hash2;
};

// Sets the root of the search up from the live position.
void(entity side, entity forced) CheckersBotSyncBoard =
{
	local entity node;

	BotPlacePieces();
	BotInitNodes();
	node = bot_node_root;
	node.n_side = side;
	node.n_forced = forced;
	node.n_static = 0;
	node.n_key1 = 0;
	node.n_key2 = 0;
	CheckersBotSumSide(side);
	CheckersBotSumSide(side.opponent);
	CheckersBotBuildHash(node);
};

// Files the live position's key next to its entry in the draw history.
void(entity side, float slot) CheckersBotRecordPosition =
{
	if ((side.opponent == world))
		return;
	CheckersBotSyncBoard(side, world);
	checkers_history_key1[slot] = bot_node_root.n_hash1;
	checkers_history_key2[slot] = bot_node_root.n_hash2;
};

float(entity node) CheckersBotGameOccurrences =
{
	local float i;
	local float oldest;
	local float count;

	count = 0;
	i = ((checkers_history_count - 1) + node.n_ply);
	oldest = (i - node.n_reversible);
	if ((oldest < 0))
		oldest = 0;
	while ((i >= checkers_history_count))
		i = (i - 2);
	while ((i >= oldest))
	{
		if ((checkers_history_key1[i] == node.n_hash1))
		{
			if ((checkers_history_key2[i] == node.n_hash2))
				count = (count + 1);
		}
		i = (i - 2);
	}
	return (count);
};

// See ChessBotRepeated. A jump resets n_reversible, so every ply looked back at
// here changed sides.
float(entity node) CheckersBotRepeated =
{
	local entity earlier;
	local float left;
	local float ply;

	left = node.n_reversible;
	if ((left < 4))
		return (FALSE);
	ply = node.n_ply;
	earlier = node;
	while (((left >= 2) && (ply >= 2)))
	{
		earlier = earlier.n_prev.n_prev;
		left = (left - 2);
		ply = (ply - 2);
		if ((earlier.n_hash1 == node.n_hash1))
		{
			if ((earlier.n_hash2 == node.n_hash2))
				return (TRUE);
		}
	}
	if ((node.n_reversible > node.n_ply))
		return ((CheckersBotGameOccurrences(node) >= 2));
	return (FALSE);
};

// ---------------------------------------------------------------------------
// Moves
// ---------------------------------------------------------------------------
#define CHECKERS_CAN_JUMP(link) \
	sq = from.link; \
	if (sq) \
	{ \
		over = sq.sq_piece; \
		if (over) \
		{ \
			if ((over.owner != piece.owner)) \
			{ \
				sq = sq.link; \
				if (sq) \
				{ \
					if (!sq.sq_piece) \
						return (TRUE); \
				} \
			} \
		} \
	}

float(entity piece) CheckersBotCanJump =
{
	local entity from;
	local entity sq;
	local entity over;

	from = piece.at;
	if (((piece.piece_dir > 0) || piece.ck_king))
	{
		CHECKERS_CAN_JUMP(sq_ne)
		CHECKERS_CAN_JUMP(sq_nw)
	}
	if (((piece.piece_dir < 0) || piece.ck_king))
	{
		CHECKERS_CAN_JUMP(sq_se)
		CHECKERS_CAN_JUMP(sq_sw)
	}
	return (FALSE);
};

float checkers_gen_list;

#define CHECKERS_JUMP(link) \
	sq = from.link; \
	if (sq) \
	{ \
		over = sq.sq_piece; \
		if (over) \
		{ \
			if ((over.owner != side)) \
			{ \
				sq = sq.link; \
				if (sq) \
				{ \
					if (!sq.sq_piece) \
					{ \
						BOT_PUSH(checkers_gen_list, (from.sq_index + (sq.sq_index * BOT_MOVE_TO))) \
					} \
				} \
			} \
		} \
	}

// Lists the jumps a side has to choose from, if any.
void(entity node) CheckersBotListJumps =
{
	local entity side;
	local entity piece;
	local entity from;
	local entity sq;
	local entity over;

	checkers_gen_list = 0;
	side = node.n_side;
	piece = side.piece_first;
	if (node.n_forced)
		piece = node.n_forced;
	while (piece)
	{
		from = piece.at;
		if (from)
		{
			if (((piece.piece_dir > 0) || piece.ck_king))
			{
				CHECKERS_JUMP(sq_nw)
				CHECKERS_JUMP(sq_ne)
			}
			if (((piece.piece_dir < 0) || piece.ck_king))
			{
				CHECKERS_JUMP(sq_sw)
				CHECKERS_JUMP(sq_se)
			}
		}
		if (node.n_forced)
			piece = world;
		else
			piece = piece.piece_next;
	}
	node.n_list1 = checkers_gen_list;
};

#define CHECKERS_STEP(link, hist) \
	sq = from.link; \
	if (sq) \
	{ \
		if (!sq.sq_piece) \
		{ \
			move = (from.sq_index + (sq.sq_index * BOT_MOVE_TO)); \
			if (((move == node.n_killer1) || (move == node.n_killer2))) \
			{ \
				BOT_PUSH(node.n_list2, move) \
			} \
			else if ((sq.hist > 0)) \
			{ \
				BOT_PUSH(node.n_list3, move) \
			} \
			else \
			{ \
				BOT_PUSH(node.n_list4, move) \
			} \
		} \
	}

void(entity node) CheckersBotListSteps =
{
	local entity piece;
	local entity from;
	local entity sq;
	local float move;

	piece = node.n_side.piece_first;
	while (piece)
	{
		from = piece.at;
		if (from)
		{
			if (piece.ck_king)
			{
				CHECKERS_STEP(sq_ne, sq_hist2)
				CHECKERS_STEP(sq_nw, sq_hist2)
				CHECKERS_STEP(sq_se, sq_hist2)
				CHECKERS_STEP(sq_sw, sq_hist2)
			}
			else if ((piece.piece_dir > 0))
			{
				CHECKERS_STEP(sq_ne, sq_hist1)
				CHECKERS_STEP(sq_nw, sq_hist1)
			}
			else
			{
				CHECKERS_STEP(sq_se, sq_hist1)
				CHECKERS_STEP(sq_sw, sq_hist1)
			}
		}
		piece = piece.piece_next;
	}
};

// Makes a legal move on the squares and fills in the next ply's node.
void(entity node, float move) CheckersBotMakeMove =
{
	local entity next;
	local entity piece;
	local entity from;
	local entity target;
	local entity captured;
	local entity captured_at;
	local float from_index;
	local float to_index;
	local float direction;
	local float crowned;
	local float score;
	local float key1;
	local float key2;

	node.n_move = move;
	to_index = floor((move / BOT_MOVE_TO));
	from_index = (move - (to_index * BOT_MOVE_TO));
	from = bot_square[from_index];
	target = bot_square[to_index];
	next = node.n_next;
	piece = from.sq_piece;
	direction = piece.piece_dir;
	captured = world;
	score = (node.n_static - (piece.cs_value * direction));
	key1 = (node.n_key1 - (piece.cs_code * from.sq_key1));
	key2 = (node.n_key2 - (piece.cs_code * from.sq_key2));
	node.n_piece = piece;
	node.n_from = from;
	node.n_to = target;
	node.n_old_type = piece.ck_king;
	node.n_old_code = piece.cs_code;
	node.n_old_value = piece.cs_value;
	from.sq_piece = world;
	target.sq_piece = piece;
	piece.at = target;
	if ((fabs((target.sq_x - from.sq_x)) == 2))
	{
		captured_at = bot_square[((from_index + to_index) / 2)];
		captured = captured_at.sq_piece;
		score = (score + (captured.cs_value * direction));
		key1 = (key1 - (captured.cs_code * captured_at.sq_key1));
		key2 = (key2 - (captured.cs_code * captured_at.sq_key2));
		captured_at.sq_piece = world;
		captured.at = world;
		node.n_captured_at = captured_at;
	}
	node.n_captured = captured;
	crowned = FALSE;
	if (!piece.ck_king)
	{
		if (((target.sq_y == 8) || (target.sq_y == 1)))
		{
			// Men only move forward, so this is the far rank.
			crowned = TRUE;
			piece.ck_king = TRUE;
			piece.cs_code = CheckersBotKeyCode(piece);
		}
	}
	piece.cs_value = CheckersBotSquareValue(piece.ck_king, target);
	next.n_static = (score + (piece.cs_value * direction));
	next.n_key1 = (key1 + (piece.cs_code * target.sq_key1));
	next.n_key2 = (key2 + (piece.cs_code * target.sq_key2));
	next.n_side = node.n_side.opponent;
	next.n_same_side = FALSE;
	next.n_forced = world;
	next.n_reversible = (node.n_reversible + 1);
	node.n_move_quiet = TRUE;
	if ((captured || crowned))
	{
		next.n_reversible = 0;
		node.n_move_quiet = FALSE;
		if ((captured && !crowned))
		{
			if (CheckersBotCanJump(piece))
			{
				next.n_side = node.n_side;
				next.n_same_side = TRUE;
				next.n_forced = piece;
			}
		}
	}
	CheckersBotBuildHash(next);
};

void(entity node) CheckersBotTakeBack =
{
	local entity piece;
	local entity sq;

	piece = node.n_piece;
	sq = node.n_to;
	sq.sq_piece = world;
	sq = node.n_from;
	sq.sq_piece = piece;
	piece.at = sq;
	piece.ck_king = node.n_old_type;
	piece.cs_code = node.n_old_code;
	piece.cs_value = node.n_old_value;
	piece = node.n_captured;
	if (piece)
	{
		sq = node.n_captured_at;
		sq.sq_piece = piece;
		piece.at = sq;
	}
};

// ---------------------------------------------------------------------------
// Evaluation
// ---------------------------------------------------------------------------

// Results of CheckersBotScanSide.
float checkers_scan_men;
float checkers_scan_kings;
float checkers_scan_progress;	// ranks advanced, summed over men
float checkers_scan_guards;	// men still on their home rank
float checkers_scan_odd_ranks;	// pieces standing on odd ranks
float checkers_scan_steps;
float checkers_scan_jumpers;	// pieces with a jump to make

#define CHECKERS_COUNT_STEP(link) \
	sq = from.link; \
	if (sq) \
	{ \
		if (!sq.sq_piece) \
			steps = (steps + 1); \
	}

// Gathers all that evaluation needs to know about one side in a single walk of
// its pieces.
void(entity side) CheckersBotScanSide =
{
	local entity piece;
	local entity from;
	local entity sq;
	local float men;
	local float kings;
	local float progress;
	local float guards;
	local float odd_ranks;
	local float steps;
	local float jumpers;
	local float y;

	men = 0;
	kings = 0;
	progress = 0;
	guards = 0;
	odd_ranks = 0;
	steps = 0;
	jumpers = 0;
	piece = side.piece_first;
	while (piece)
	{
		from = piece.at;
		if (from)
		{
			y = from.sq_y;
			if ((y & 1))
				odd_ranks = (odd_ranks + 1);
			if (piece.ck_king)
			{
				kings = (kings + 1);
				CHECKERS_COUNT_STEP(sq_ne)
				CHECKERS_COUNT_STEP(sq_nw)
				CHECKERS_COUNT_STEP(sq_se)
				CHECKERS_COUNT_STEP(sq_sw)
			}
			else
			{
				men = (men + 1);
				if ((piece.piece_dir > 0))
				{
					y = (y - 1);
					CHECKERS_COUNT_STEP(sq_ne)
					CHECKERS_COUNT_STEP(sq_nw)
				}
				else
				{
					y = (8 - y);
					CHECKERS_COUNT_STEP(sq_se)
					CHECKERS_COUNT_STEP(sq_sw)
				}
				progress = (progress + y);
				if (!y)
					guards = (guards + 1);
			}
			if (CheckersBotCanJump(piece))
				jumpers = (jumpers + 1);
		}
		piece = piece.piece_next;
	}
	checkers_scan_men = men;
	checkers_scan_kings = kings;
	checkers_scan_progress = progress;
	checkers_scan_guards = guards;
	checkers_scan_odd_ranks = odd_ranks;
	checkers_scan_steps = steps;
	checkers_scan_jumpers = jumpers;
};

float(float guards, float total_pieces) CheckersBotBackRankScore =
{
	local float score;

	if ((guards > 2))
		guards = 2;
	score = (guards * 3);
	if ((guards == 2))
		score = (score + 3);
	if ((total_pieces <= 8))
		score = (score * 0.5);
	return (score);
};

float(entity sq, entity side) CheckersBotManAt =
{
	if (!sq.sq_piece)
		return (FALSE);
	return (((sq.sq_piece.owner == side) && !sq.sq_piece.ck_king));
};

// Standard squares 1/5-6 and their reflection form the double corners. corner
// is the one on the home rank; its neighbours there are two files away.
float(entity corner, entity side) CheckersBotDoubleCornerScore =
{
	if (!CheckersBotManAt(corner, side))
		return (0);
	if ((side.bot_dir > 0))
	{
		if ((CheckersBotManAt(corner.sq_ne, side) || CheckersBotManAt(corner.sq_nw, side)))
			return (7);
		return (2);
	}
	if ((CheckersBotManAt(corner.sq_se, side) || CheckersBotManAt(corner.sq_sw, side)))
		return (7);
	return (2);
};

// Who has the move in an even ending: positive when white does. odd_ranks
// counts both sides' pieces standing on odd ranks.
float(entity side, float odd_ranks, float total_pieces) CheckersBotOppositionScore =
{
	local float bonus;

	if ((total_pieces <= 6))
		bonus = 6;
	else if ((total_pieces <= 8))
		bonus = 4;
	else
		bonus = 2;
	if ((side.bot_dir > 0))
	{
		if ((odd_ranks & 1))
			return (bonus);
		return (0 - bonus);
	}
	if (((total_pieces - odd_ranks) & 1))
		return (0 - bonus);
	return (bonus);
};

// Drives the winning kings towards a last lone piece.
float(entity hunter, entity prey) CheckersBotPressureScore =
{
	local entity target;
	local entity piece;
	local float dx;
	local float dy;
	local float nearest;
	local float left;
	local float right;
	local float below;
	local float above;
	local float score;

	target = prey.piece_first;
	while (!target.at)
		target = target.piece_next;
	nearest = 99;
	left = FALSE;
	right = FALSE;
	below = FALSE;
	above = FALSE;
	piece = hunter.piece_first;
	while (piece)
	{
		if ((piece.at && piece.ck_king))
		{
			dx = (piece.at.sq_x - target.at.sq_x);
			dy = (piece.at.sq_y - target.at.sq_y);
			if (((fabs(dx) + fabs(dy)) < nearest))
				nearest = (fabs(dx) + fabs(dy));
			if ((dx < 0)) left = TRUE;
			if ((dx > 0)) right = TRUE;
			if ((dy < 0)) below = TRUE;
			if ((dy > 0)) above = TRUE;
		}
		piece = piece.piece_next;
	}
	if ((nearest == 99))
		return (0);
	score = ((14 - nearest) * 2);
	if ((left && right)) score = (score + 8);
	if ((below && above)) score = (score + 8);
	if ((target.ck_king && ((target.at.sq_loc == 71) || (target.at.sq_loc == 28))))
		score = (score - 6);
	return (score);
};

// Scores a position for its side to move, which must have no jump to make.
float(entity node) CheckersBotEvaluate =
{
	local entity white;
	local entity black;
	local float men;
	local float kings;
	local float progress;
	local float guards;
	local float odd_ranks;
	local float steps;
	local float jumpers;
	local float total_pieces;
	local float total_men;
	local float white_count;
	local float black_count;
	local float material;
	local float score;

	white = node.n_side;
	black = white.opponent;
	if ((white.bot_dir < 0))
	{
		black = node.n_side;
		white = black.opponent;
	}
	CheckersBotScanSide(white);
	men = checkers_scan_men;
	kings = checkers_scan_kings;
	progress = checkers_scan_progress;
	guards = checkers_scan_guards;
	odd_ranks = checkers_scan_odd_ranks;
	steps = checkers_scan_steps;
	jumpers = checkers_scan_jumpers;
	CheckersBotScanSide(black);
	// A side that cannot move has lost.
	if ((node.n_side == white))
	{
		if (!(steps + jumpers))
			return ((node.n_ply - BOT_MATE));
	}
	else if (!(checkers_scan_steps + checkers_scan_jumpers))
		return ((node.n_ply - BOT_MATE));
	white_count = (men + kings);
	black_count = (checkers_scan_men + checkers_scan_kings);
	total_pieces = (white_count + black_count);
	total_men = (men + checkers_scan_men);
	score = ((node.n_static + ((steps - checkers_scan_steps) * 2)) + ((jumpers - checkers_scan_jumpers) * 16));
	progress = (progress - checkers_scan_progress);
	if ((total_men >= 16))
		score = (score + (progress * 2));
	else if ((total_men >= 9))
		score = (score + progress);
	else
		score = (score + (progress * 3));
	score = (score + CheckersBotBackRankScore(guards, total_pieces));
	score = (score - CheckersBotBackRankScore(checkers_scan_guards, total_pieces));
	score = (score + CheckersBotDoubleCornerScore(bot_square[48], white));
	score = (score - CheckersBotDoubleCornerScore(bot_square[15], black));
	// Being ahead counts for more the fewer pieces are left.
	material = (((men - checkers_scan_men) * 100) + ((kings - checkers_scan_kings) * 175));
	if ((total_pieces < 24))
		score = (score + ((material * (24 - total_pieces)) / 48));
	if (((white_count == black_count) && (total_pieces <= 10)))
		score = (score + CheckersBotOppositionScore(node.n_side, (odd_ranks + checkers_scan_odd_ranks), total_pieces));
	if ((total_pieces <= 6))
	{
		if ((((material > 0) && (black_count == 1)) && (white_count > 1)))
			score = (score + CheckersBotPressureScore(white, black));
		else if ((((material < 0) && (white_count == 1)) && (black_count > 1)))
			score = (score - CheckersBotPressureScore(black, white));
	}
	// Whole points, so that a null window has nothing inside it.
	return ((rint((score * node.n_side.bot_dir)) + 2));
};

// ---------------------------------------------------------------------------
// The search
// ---------------------------------------------------------------------------
#define CHECKERS_POP(list) \
	if (list) \
	{ \
		move = bot_move_stack[list]; \
		link = floor((move / BOT_MOVE_LINK)); \
		list = link; \
		return ((move - (link * BOT_MOVE_LINK))); \
	}

// Hands out a node's moves in the order they should be searched, 0 at the end.
float(entity node) CheckersBotNextMove =
{
	local float move;
	local float link;

	if ((node.n_ply == 0))
	{
		if ((bot_root_index > bot_root_count))
			return (0);
		move = bot_move_stack[bot_root_index];
		bot_root_index = (bot_root_index + 1);
		return (move);
	}
	if (node.n_stage)
	{
		// The remembered move goes first. It is played only once the lists show
		// that it is really there.
		node.n_stage = 0;
		if (node.n_hash_move)
			return (node.n_hash_move);
	}
	CHECKERS_POP(node.n_list1)
	CHECKERS_POP(node.n_list2)
	CHECKERS_POP(node.n_list3)
	CHECKERS_POP(node.n_list4)
	return (0);
};

// Is the remembered move among the ones just listed? Forgets it if not.
void(entity node) CheckersBotCheckHashMove =
{
	local float index;
	local float last;
	local float move;
	local float listed;

	move = node.n_hash_move;
	index = node.n_stack;
	last = bot_move_top;
	while ((index < last))
	{
		listed = bot_move_stack[index];
		if (((listed - (floor((listed / BOT_MOVE_LINK)) * BOT_MOVE_LINK)) == move))
			return;
		index = (index + 1);
	}
	node.n_hash_move = 0;
};

// Opens a position. Returns TRUE if it is settled at once, with the score in
// bot_value, and FALSE if its moves have to be searched.
float(entity node) CheckersBotEnterNode =
{
	local float depth;

	node.n_best = (0 - BOT_INFINITY);
	node.n_best_move = 0;
	node.n_hash_move = 0;
	node.n_count = 0;
	node.n_quiets = 0;
	node.n_stage = 0;
	node.n_stack = bot_move_top;
	node.n_first_alpha = node.n_alpha;
	node.n_list1 = 0;
	node.n_list2 = 0;
	node.n_list3 = 0;
	node.n_list4 = 0;
	if ((node.n_ply == 0))
		return (FALSE);
	if ((node.n_ply >= BOT_MAX_PLY))
	{
		bot_value = CheckersBotEvaluate(node);
		return (TRUE);
	}
	CheckersBotListJumps(node);
	depth = node.n_depth;
	if (!node.n_list1)
	{
		if (((node.n_reversible >= CHECKERS_NO_PROGRESS_LIMIT) || CheckersBotRepeated(node)))
		{
			// A side with no moves has lost, which outranks either draw.
			CheckersBotScanSide(node.n_side);
			bot_value = 0;
			if (!checkers_scan_steps)
				bot_value = (node.n_ply - BOT_MATE);
			return (TRUE);
		}
		if ((depth <= 0))
		{
			bot_value = CheckersBotEvaluate(node);
			return (TRUE);
		}
	}
	else if (((depth <= (0 - checkers_qdepth)) && !node.n_forced))
	{
		bot_value = CheckersBotEvaluate(node);
		return (TRUE);
	}
	// Scores near the no-progress limit depend on how the position was reached.
	if (((depth > 0) && (node.n_reversible < 60)))
	{
		if (BotProbeHash(node))
		{
			bot_move_top = node.n_stack;
			return (TRUE);
		}
	}
	if (!node.n_list1)
		CheckersBotListSteps(node);
	if (node.n_hash_move)
	{
		CheckersBotCheckHashMove(node);
		node.n_stage = 1;
	}
	return (FALSE);
};

// Runs the search until it has looked at work_end positions or finished the
// current iteration. Returns TRUE when the iteration is finished.
float(float work_end) CheckersBotRunSearch =
{
	local entity node;
	local entity next;
	local float state;
	local float value;
	local float move;
	local float redo;
	local float depth;
	local float alpha;
	local float beta;

	node = bot_node_now;
	state = bot_state;
	while (TRUE)
	{
		if ((state == BOT_STATE_ENTER))
		{
			if ((checkers_bot_work >= work_end))
			{
				bot_node_now = node;
				bot_state = state;
				return (FALSE);
			}
			checkers_bot_work = (checkers_bot_work + 1);
			state = BOT_STATE_NEXT;
			if (CheckersBotEnterNode(node))
			{
				bot_move_top = node.n_stack;
				state = BOT_STATE_LEAVE;
			}
		}
		else if ((state == BOT_STATE_NEXT))
		{
			move = CheckersBotNextMove(node);
			if ((((move == node.n_hash_move) && node.n_count) && move))
			{
				// Already searched ahead of the others.
			}
			else if (!move)
			{
				value = node.n_best;
				if ((node.n_count == 0))
					value = (node.n_ply - BOT_MATE);
				bot_move_top = node.n_stack;
				if (((node.n_depth > 0) && node.n_ply))
					BotStoreHash(node, value);
				bot_value = value;
				state = BOT_STATE_LEAVE;
			}
			else
			{
				CheckersBotMakeMove(node, move);
				next = node.n_next;
				node.n_count = (node.n_count + 1);
				alpha = node.n_alpha;
				beta = node.n_beta;
				depth = (node.n_depth - 1);
				// The rest of a multi-jump is part of the same move.
				if (next.n_same_side)
					depth = node.n_depth;
				redo = BOT_REDO_FULL;
				if (((node.n_count > 1) && !checkers_noise))
				{
					if (((beta - alpha) > 1))
					{
						redo = BOT_REDO_WINDOW;
						beta = (alpha + 1);
					}
					if (node.n_move_quiet)
					{
						node.n_quiets = (node.n_quiets + 1);
						if (((depth >= 2) && (node.n_quiets > 3)))
						{
							redo = BOT_REDO_DEPTH;
							depth = (depth - 1);
						}
					}
				}
				if (next.n_same_side)
				{
					next.n_alpha = alpha;
					next.n_beta = beta;
				}
				else
				{
					next.n_alpha = (0 - beta);
					next.n_beta = (0 - alpha);
				}
				next.n_depth = depth;
				node.n_redo = redo;
				node = next;
				state = BOT_STATE_ENTER;
			}
		}
		else
		{
			// bot_value is the score of node, whose parent takes it up.
			if ((node.n_ply == 0))
			{
				bot_node_now = node;
				bot_state = state;
				return (TRUE);
			}
			value = (0 - bot_value);
			if (node.n_same_side)
				value = bot_value;
			next = node;
			node = node.n_prev;
			redo = node.n_redo;
			state = BOT_STATE_NEXT;
			if (((redo != BOT_REDO_FULL) && (value > node.n_alpha)) && ((redo == BOT_REDO_DEPTH) || (value < node.n_beta)))
			{
				// Better than expected: look again, properly this time.
				alpha = node.n_alpha;
				beta = node.n_beta;
				node.n_redo = BOT_REDO_FULL;
				if (((redo == BOT_REDO_DEPTH) && ((beta - alpha) > 1)))
				{
					beta = (alpha + 1);
					node.n_redo = BOT_REDO_WINDOW;
				}
				if (next.n_same_side)
				{
					next.n_alpha = alpha;
					next.n_beta = beta;
					next.n_depth = node.n_depth;
				}
				else
				{
					next.n_alpha = (0 - beta);
					next.n_beta = (0 - alpha);
					next.n_depth = (node.n_depth - 1);
				}
				node = next;
				state = BOT_STATE_ENTER;
			}
			else
			{
				CheckersBotTakeBack(node);
				if (((node.n_ply == 0) && checkers_noise))
					value = (value + floor((random() * checkers_noise)));
				if ((value > node.n_best))
				{
					node.n_best = value;
					node.n_best_move = node.n_move;
					if ((node.n_ply == 0))
						bot_root_best = (bot_root_index - 1);
				}
				if (((value > node.n_alpha) && (node.n_ply || !checkers_noise)))
				{
					node.n_alpha = value;
					if ((value >= node.n_beta))
					{
						bot_move_top = node.n_stack;
						if ((node.n_depth > 0))
						{
							if (node.n_move_quiet)
							{
								if ((node.n_killer1 != node.n_move))
								{
									node.n_killer2 = node.n_killer1;
									node.n_killer1 = node.n_move;
								}
								next = node.n_to;
								if (node.n_old_type)
									next.sq_hist2 = TRUE;
								else
									next.sq_hist1 = TRUE;
							}
							BotStoreHash(node, node.n_best);
						}
						bot_value = node.n_best;
						state = BOT_STATE_LEAVE;
					}
				}
			}
		}
	}
	return (FALSE);
};

// ---------------------------------------------------------------------------
// Strength
// ---------------------------------------------------------------------------
float CHECKERS_BOT_LEVELS = 7;

float() CheckersBotConfiguredLevel =
{
	local float level;

	level = floor(cvar("checkersbotdepth"));
	if ((level < 1))
		level = floor(cvar("botdepth"));
	if ((level < 1))
		level = 3;
	if ((level > CHECKERS_BOT_LEVELS))
		level = CHECKERS_BOT_LEVELS;
	return (level);
};

// See ChessBotApplyLevel.
void() CheckersBotApplyLevel =
{
	local float level;
	local float configured;

	level = CheckersBotConfiguredLevel();
	checkers_noise = 0;
	checkers_qdepth = 8;
	if ((level == 1))
	{
		checkers_bot_target_depth = 1;
		checkers_bot_work_limit = 1000;
		checkers_noise = 60;
	}
	else if ((level == 2))
	{
		checkers_bot_target_depth = 2;
		checkers_bot_work_limit = 1500;
	}
	else if ((level == 3))
	{
		checkers_bot_target_depth = 3;
		checkers_bot_work_limit = 2000;
	}
	else if ((level == 4))
	{
		checkers_bot_target_depth = 4;
		checkers_bot_work_limit = 4000;
	}
	else if ((level == 5))
	{
		checkers_bot_target_depth = 6;
		checkers_bot_work_limit = 8000;
	}
	else if ((level == 6))
	{
		checkers_bot_target_depth = 9;
		checkers_bot_work_limit = 16000;
	}
	else
	{
		checkers_bot_target_depth = 14;
		checkers_bot_work_limit = 48000;
	}
	configured = floor(cvar("checkersbotwork"));
	if ((configured > 0))
	{
		if ((configured < 100))
			configured = 100;
		if ((configured > 200000))
			configured = 200000;
		checkers_bot_work_limit = configured;
	}
	configured = floor(cvar("botqdepth"));
	if ((configured >= 0))
	{
		if ((configured > 8))
			configured = 8;
		checkers_qdepth = configured;
	}
};

// ---------------------------------------------------------------------------
// Scheduling
// ---------------------------------------------------------------------------

// Lists the root moves at the bottom of the stack, shuffled, since the first of
// several equally good moves is the one that gets played.
void() CheckersBotListRootMoves =
{
	local entity node;
	local float move;
	local float i;
	local float count;

	node = bot_node_root;
	bot_move_top = 300;
	node.n_stage = 0;
	node.n_list2 = 0;
	node.n_list3 = 0;
	node.n_list4 = 0;
	CheckersBotListJumps(node);
	if ((!node.n_list1 && !node.n_forced))
		CheckersBotListSteps(node);
	node.n_ply = 1;	// ask for generated moves, not for the root list
	count = 0;
	move = CheckersBotNextMove(node);
	while (move)
	{
		count = (count + 1);
		i = (1 + floor((random() * count)));
		if ((i > count))
			i = count;
		if ((i != count))
			bot_move_stack[count] = bot_move_stack[i];
		bot_move_stack[i] = move;
		move = CheckersBotNextMove(node);
	}
	node.n_ply = 0;
	bot_root_count = count;
};

void() CheckersBotStartIteration =
{
	bot_node_root.n_depth = checkers_bot_search_depth;
	BotStartIteration();
};

void() CheckersBotStartSearch =
{
	checkers_bot_side = current_turn;
	if (checkers_must_jump)
		CheckersBotSyncBoard(current_turn, current_selected);
	else
		CheckersBotSyncBoard(current_turn, world);
	bot_node_root.n_reversible = checkers_no_progress_plies;
	if (checkers_must_jump)
		bot_node_root.n_reversible = 0;
	BotClearOrdering();
	CheckersBotApplyLevel();
	checkers_bot_search_depth = 1;
	checkers_bot_completed_depth = 0;
	checkers_bot_best_piece = world;
	checkers_bot_best_dest = 0;
	checkers_bot_best_score = (0 - BOT_INFINITY);
	checkers_bot_work = 0;
	checkers_bot_searching = TRUE;
	checkers_bot_checksum_before = CheckersBotPositionChecksum();
	checkers_bot_count_before = CheckersBotLiveCount();
	CheckersBotListRootMoves();
	CheckersBotStartIteration();
};

// See ChessBotAcceptBestMove.
void() CheckersBotAcceptBestMove =
{
	local entity from;
	local entity target;
	local float move;
	local float to_index;

	if (!bot_root_best)
		return;
	move = BotPromoteRootMove();
	checkers_bot_best_score = bot_node_root.n_best;
	to_index = floor((move / BOT_MOVE_TO));
	target = bot_square[to_index];
	from = bot_square[(move - (to_index * BOT_MOVE_TO))];
	checkers_bot_best_piece = EntityAtLoc(from.sq_loc);
	checkers_bot_best_dest = target.sq_loc;
};

// Plays the chosen move, or finds out why there is none.
void() CheckersBotFinishSearch =
{
	checkers_bot_searching = FALSE;
	if (cvar("botdebug"))
	{
		bprint("** Checkers computer completed depth ");
		bprint(ftos(checkers_bot_completed_depth));
		bprint(", positions ");
		bprint(ftos(checkers_bot_work));
		bprint(", score ");
		bprint(ftos(checkers_bot_best_score));
		bprint("\n");
	}
	if (((CheckersBotPositionChecksum() != checkers_bot_checksum_before) || (CheckersBotLiveCount() != checkers_bot_count_before)))
	{
		CheckersBotFailSafe("the board changed during the search");
		return;
	}
	if ((checkers_bot_best_piece == world))
	{
		if (!CheckersSideHasLegalMove(current_turn))
			CheckCheckersGameOver();
		else
			CheckersBotFailSafe("no completed move despite legal moves");
		return;
	}
	if (!CheckersExecuteBotMove(current_turn, checkers_bot_best_piece, checkers_bot_best_dest))
		CheckersBotFailSafe("live validation rejected selected move");
};

void() CheckersBotThink =
{
	local float finished;

	if ((((!game_checkers || gameover) || (current_turn == world)) || !current_turn.is_bot))
	{
		if ((self == checkers_bot_thinker))
			checkers_bot_thinker = world;
		checkers_bot_searching = FALSE;
		remove(self);
		return;
	}
	if (action_flag)
	{
		self.nextthink = (time + 0.2);
		return;
	}
	if (((current_turn.owner != world) && current_turn.owner.menu_screen))
	{
		self.nextthink = (time + 0.5);
		return;
	}
	if ((!bot_think_announced && (time >= bot_think_deadline)))
	{
		mysprint(current_turn, "Computer thinking\n");
		bot_think_announced = TRUE;
	}
	if (!checkers_bot_searching)
		CheckersBotStartSearch();
	finished = CheckersBotRunSearch((checkers_bot_work + BotBatchSize()));
	if ((!finished && ((checkers_bot_work < checkers_bot_work_limit) || !checkers_bot_completed_depth)))
	{
		self.nextthink = (time + 0.01);
		return;
	}
	CheckersBotAcceptBestMove();
	if (finished)
	{
		checkers_bot_completed_depth = checkers_bot_search_depth;
		// Looking further cannot change an only move or improve on a win.
		if ((((checkers_bot_search_depth < checkers_bot_target_depth) && (bot_root_count > 1)) && (fabs(checkers_bot_best_score) < (BOT_MATE - 1000))))
		{
			checkers_bot_search_depth = (checkers_bot_search_depth + 1);
			CheckersBotStartIteration();
			self.nextthink = (time + 0.01);
			return;
		}
	}
	// Playing the move may already schedule the next jump of a multi-jump.
	checkers_bot_thinker = world;
	CheckersBotFinishSearch();
	remove(self);
};

void() CheckersCancelBotSearch =
{
	if ((checkers_bot_thinker != world))
	{
		remove(checkers_bot_thinker);
		checkers_bot_thinker = world;
	}
	checkers_bot_searching = FALSE;
};

void() CheckersMaybeScheduleBotTurn =
{
	CheckersCancelBotSearch();
	if (((!game_checkers || gameover) || (current_turn == world)))
	{
		return;
	}
	if (!current_turn.is_bot)
	{
		return;
	}
	if (action_flag)
	{
		return;
	}
	checkers_bot_thinker = spawn();
	setmodel(checkers_bot_thinker, "progs/null.mdl");
	checkers_bot_thinker.think = CheckersBotThink;
	checkers_bot_thinker.nextthink = (time + CheckersBotDelay());
	bot_think_deadline = (time + BOT_THINK_ANNOUNCE_DELAY);
	bot_think_announced = FALSE;
};
