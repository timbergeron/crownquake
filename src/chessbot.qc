// Vanilla-compatible chess search and scheduling.
//
// The search is an alpha-beta tree walked with explicit per-ply state instead of
// recursion, so it can be cut into even slices of work and spread over frames.
// It runs entirely on the squares of botboard.qc.

float chess_bot_white_pawns[9];
float chess_bot_black_pawns[9];
float chess_bot_white_pawn_min[9];
float chess_bot_black_pawn_max[9];
float chess_bot_repetition_key1[64];
float chess_bot_repetition_key2[64];
float chess_bot_repetition_count;

.float cs_type;	// piece: CHESS_PAWN to CHESS_KING, as promoted in the search
.float cs_moved;
.float cs_code;	// piece: what it contributes to the position key, times the square
.float cs_value;	// piece: material and placement on its square
.float cs_material;	// piece: material, 0 for pawns and kings

float chess_qdepth;
float chess_noise;
float chess_root_captures;

// Multiplies a square's key. Unmoved kings and rooks count as pieces of their
// own, since castling depends on them. 32 products of at most 18 bits add up
// exactly in a float.
float(entity piece) ChessBotKeyCode =
{
	local float code;

	code = (piece.cs_type * 2);
	if ((piece.piece_dir < 0))
		code = (code + 1);
	if (!piece.cs_moved)
	{
		if ((piece.cs_type == CHESS_KING))
			return ((code + 2));
		if ((piece.cs_type == CHESS_ROOK))
			return ((code + 8));
	}
	return (code);
};

// Material and placement of a piece standing on a square.
float(float piece_type, float direction, entity sq) ChessBotSquareValue =
{
	local float score;

	if ((piece_type == CHESS_PAWN))
	{
		if ((direction > 0))
			score = (90 + (sq.sq_y * 5));
		else
			score = (135 - (sq.sq_y * 5));
		if (((sq.sq_x >= 3) && (sq.sq_x <= 6)))
			score = (score + 3);
		return (score);
	}
	if ((piece_type == CHESS_KNIGHT))
		return ((320 + (sq.sq_center * 6)));
	if ((piece_type == CHESS_BISHOP))
		return ((330 + (sq.sq_center * 3)));
	if ((piece_type == CHESS_ROOK))
	{
		if ((direction > 0))
		{
			if ((sq.sq_y == 7))
				return (512);
		}
		else if ((sq.sq_y == 2))
			return (512);
		return (500);
	}
	if ((piece_type == CHESS_QUEEN))
		return ((900 + sq.sq_center));
	return (0);
};

float(float piece_type) ChessBotTypeMaterial =
{
	if ((piece_type == CHESS_KNIGHT)) return (320);
	if ((piece_type == CHESS_BISHOP)) return (330);
	if ((piece_type == CHESS_ROOK)) return (500);
	if ((piece_type == CHESS_QUEEN)) return (900);
	return (0);
};

// Adds one side's pieces to the sums the search keeps up to date move by move.
void(entity side) ChessBotSumSide =
{
	local entity piece;
	local entity node;
	local entity sq;
	local float material;

	node = bot_node_root;
	material = 0;
	piece = side.piece_first;
	while (piece)
	{
		sq = piece.at;
		if (sq)
		{
			piece.cs_type = ChessPieceType(piece);
			piece.cs_moved = piece.hasmoved;
			piece.cs_code = ChessBotKeyCode(piece);
			piece.cs_value = ChessBotSquareValue(piece.cs_type, piece.piece_dir, sq);
			piece.cs_material = ChessBotTypeMaterial(piece.cs_type);
			if ((piece.cs_type == CHESS_KING))
				side.bot_king = piece;
			material = (material + piece.cs_material);
			node.n_static = (node.n_static + (piece.cs_value * side.bot_dir));
			node.n_key1 = (node.n_key1 + (piece.cs_code * sq.sq_key1));
			node.n_key2 = (node.n_key2 + (piece.cs_code * sq.sq_key2));
			if ((piece.cs_type == CHESS_PAWN))
			{
				node.n_pawn_key1 = (node.n_pawn_key1 + (piece.cs_code * sq.sq_key1));
				node.n_pawn_key2 = (node.n_pawn_key2 + (piece.cs_code * sq.sq_key2));
			}
		}
		piece = piece.piece_next;
	}
	if ((side.bot_dir > 0))
		node.n_white_material = material;
	else
		node.n_black_material = material;
};

// Completes the position key with the side to move and any en passant square.
void(entity node) ChessBotBuildHash =
{
	local float hash1;
	local float hash2;

	hash1 = node.n_key1;
	hash2 = node.n_key2;
	if ((node.n_side.bot_dir < 0))
	{
		hash1 = (hash1 + 100003);
		hash2 = (hash2 + 70001);
	}
	if (node.n_ep)
	{
		hash1 = (hash1 + (node.n_ep.sq_key1 * 29));
		hash2 = (hash2 + (node.n_ep.sq_key2 * 29));
	}
	node.n_hash1 = hash1;
	node.n_hash2 = hash2;
};

// An en passant square counts only if an enemy pawn stands ready to use it, so
// that otherwise equal positions compare equal.
entity(entity landing, float direction) ChessBotEnPassantSquare =
{
	local entity piece;
	local float usable;

	usable = FALSE;
	if (landing.sq_e)
	{
		piece = landing.sq_e.sq_piece;
		if (piece)
			usable = ((piece.cs_type == CHESS_PAWN) && (piece.piece_dir != direction));
	}
	if ((!usable && landing.sq_w))
	{
		piece = landing.sq_w.sq_piece;
		if (piece)
			usable = ((piece.cs_type == CHESS_PAWN) && (piece.piece_dir != direction));
	}
	if (!usable)
		return (world);
	if ((direction > 0))
		return (landing.sq_s);
	return (landing.sq_n);
};

// Sets the root of the search up from the live position.
void(entity side) ChessBotSyncBoard =
{
	local entity node;
	local entity mover;

	BotPlacePieces();
	BotInitNodes();
	node = bot_node_root;
	node.n_side = side;
	node.n_ep = world;
	node.n_static = 0;
	node.n_key1 = 0;
	node.n_key2 = 0;
	node.n_pawn_key1 = 0;
	node.n_pawn_key2 = 0;
	ChessBotSumSide(side);
	ChessBotSumSide(side.opponent);
	mover = side.opponent;
	if ((mover.last_moved != world))
	{
		if (((mover.last_moved.cs_type == CHESS_PAWN) && (mover.last_moved.at != world)))
		{
			// Only a pawn's double step changes the location code by exactly 2.
			if ((((mover.last_moved.at.sq_piece == mover.last_moved) && (mover.last_moved.at.sq_loc == mover.last_move_to)) && (fabs((mover.last_move_to - mover.last_move_from)) == 2)))
				node.n_ep = ChessBotEnPassantSquare(mover.last_moved.at, mover.bot_dir);
		}
	}
	ChessBotBuildHash(node);
};

void() ChessBotResetRepetition =
{
	chess_bot_repetition_count = 0;
};

void(entity side) ChessBotRecordPosition =
{
	local float i;

	if (((game_checkers || (side == world)) || !ChessOccupancyValid()))
		return;
	if ((side.opponent == world))
		return;
	ChessBotSyncBoard(side);
	if ((chess_bot_repetition_count >= 64))
	{
		i = 1;
		while ((i < 64))
		{
			chess_bot_repetition_key1[(i - 1)] = chess_bot_repetition_key1[i];
			chess_bot_repetition_key2[(i - 1)] = chess_bot_repetition_key2[i];
			i = (i + 1);
		}
		chess_bot_repetition_count = 63;
	}
	chess_bot_repetition_key1[chess_bot_repetition_count] = bot_node_root.n_hash1;
	chess_bot_repetition_key2[chess_bot_repetition_count] = bot_node_root.n_hash2;
	chess_bot_repetition_count = (chess_bot_repetition_count + 1);
};

// How often a position has been on the board in this game. Only entries an even
// number of plies back, with no capture or pawn move since, can match.
float(entity node) ChessBotGameOccurrences =
{
	local float i;
	local float oldest;
	local float count;

	count = 0;
	oldest = (((chess_bot_repetition_count - 1) + node.n_ply) - node.n_reversible);
	if ((oldest < 0))
		oldest = 0;
	i = ((chess_bot_repetition_count - 1) + node.n_ply);
	while ((i >= chess_bot_repetition_count))
		i = (i - 2);
	while ((i >= oldest))
	{
		if ((chess_bot_repetition_key1[i] == node.n_hash1))
		{
			if ((chess_bot_repetition_key2[i] == node.n_hash2))
				count = (count + 1);
		}
		i = (i - 2);
	}
	return (count);
};

// A position met before in this line is a draw, and so is one that has already
// been on the board twice. Only positions an even number of plies back can match,
// and none from before the last capture or pawn move.
float(entity node) ChessBotRepeated =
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
		return ((ChessBotGameOccurrences(node) >= 2));
	return (FALSE);
};

// Finds each side's pawn count and rearmost pawn on every file.
void(entity side) ChessBotMapPawns =
{
	local entity piece;
	local float file_num;
	local float rank_num;

	piece = side.piece_first;
	while ((piece != world))
	{
		if (((piece.at != world) && (piece.cs_type == CHESS_PAWN)))
		{
			file_num = piece.at.sq_x;
			rank_num = piece.at.sq_y;
			if ((piece.piece_dir > 0))
			{
				chess_bot_white_pawns[file_num] = (chess_bot_white_pawns[file_num] + 1);
				if ((rank_num < chess_bot_white_pawn_min[file_num]))
					chess_bot_white_pawn_min[file_num] = rank_num;
			}
			else
			{
				chess_bot_black_pawns[file_num] = (chess_bot_black_pawns[file_num] + 1);
				if ((rank_num > chess_bot_black_pawn_max[file_num]))
					chess_bot_black_pawn_max[file_num] = rank_num;
			}
		}
		piece = piece.piece_next;
	}
};

float(entity pawn) ChessBotPawnStructureScore =
{
	local float score;
	local float x;
	local float y;
	local float file_num;
	local float advance;
	local float adjacent_pawn;
	local float passed;
	local float is_white;

	is_white = (pawn.piece_dir > 0);
	score = 0;
	x = pawn.at.sq_x;
	y = pawn.at.sq_y;
	if (is_white)
		advance = (y - 2);
	else
		advance = (7 - y);
	// Doubled pawns obstruct one another and are harder to defend.
	if (is_white)
		score = (score - ((chess_bot_white_pawns[x] - 1) * 8));
	else
		score = (score - ((chess_bot_black_pawns[x] - 1) * 8));
	// A pawn is isolated when neither neighboring file contains a friendly pawn.
	adjacent_pawn = FALSE;
	file_num = (x - 1);
	while ((file_num <= (x + 1)))
	{
		if ((((file_num >= 1) && (file_num <= 8)) && (file_num != x)))
		{
			if (is_white)
			{
				if ((chess_bot_white_pawns[file_num] > 0))
					adjacent_pawn = TRUE;
			}
			else if ((chess_bot_black_pawns[file_num] > 0))
				adjacent_pawn = TRUE;
		}
		file_num = (file_num + 1);
	}
	if (!adjacent_pawn)
		score = (score - 10);
	// Passed pawns have no opposing pawn ahead on their own or adjacent files.
	passed = TRUE;
	file_num = (x - 1);
	while ((file_num <= (x + 1)))
	{
		if (((file_num >= 1) && (file_num <= 8)))
		{
			if (is_white)
			{
				if ((chess_bot_black_pawn_max[file_num] > y))
					passed = FALSE;
			}
			else if ((chess_bot_white_pawn_min[file_num] < y))
				passed = FALSE;
		}
		file_num = (file_num + 1);
	}
	if (passed)
		score = (score + 15 + (advance * 8));
	return (score);
};

float(entity side) ChessBotPawnStructureTotal =
{
	local entity piece;
	local float total;

	total = 0;
	piece = side.piece_first;
	while ((piece != world))
	{
		if (((piece.at != world) && (piece.cs_type == CHESS_PAWN)))
			total = (total + ChessBotPawnStructureScore(piece));
		piece = piece.piece_next;
	}
	return (total);
};

// Pawns move in few of the positions a search visits, so their structure is
// kept in a small direct-mapped cache. An entry depends on nothing but the
// pawns named by its key and never goes stale; the zeroed initial entries are
// correct for a board without pawns.
float CHESS_PAWN_CACHE_SIZE = 251;
float chess_pawn_cache_key1[251];
float chess_pawn_cache_key2[251];
float chess_pawn_cache_white[251];
float chess_pawn_cache_black[251];
float chess_pawn_cache_white_files[251];
float chess_pawn_cache_black_files[251];
// The entry for the position being evaluated. In the file masks, bit x-1 is set
// when that side has a pawn on file x.
float chess_pawn_key1;
float chess_pawn_key2;
float chess_pawn_white;
float chess_pawn_black;
float chess_pawn_white_files;
float chess_pawn_black_files;

void(entity node) ChessBotLoadPawnStructure =
{
	local entity side;
	local float slot;
	local float file_num;
	local float bit;

	if (((chess_pawn_key1 == node.n_pawn_key1) && (chess_pawn_key2 == node.n_pawn_key2)))
		return;
	chess_pawn_key1 = node.n_pawn_key1;
	chess_pawn_key2 = node.n_pawn_key2;
	slot = (chess_pawn_key1 - (floor((chess_pawn_key1 / CHESS_PAWN_CACHE_SIZE)) * CHESS_PAWN_CACHE_SIZE));
	if (((chess_pawn_cache_key1[slot] == chess_pawn_key1) && (chess_pawn_cache_key2[slot] == chess_pawn_key2)))
	{
		chess_pawn_white = chess_pawn_cache_white[slot];
		chess_pawn_black = chess_pawn_cache_black[slot];
		chess_pawn_white_files = chess_pawn_cache_white_files[slot];
		chess_pawn_black_files = chess_pawn_cache_black_files[slot];
		return;
	}
	side = node.n_side;
	file_num = 1;
	while ((file_num <= 8))
	{
		chess_bot_white_pawns[file_num] = 0;
		chess_bot_black_pawns[file_num] = 0;
		chess_bot_white_pawn_min[file_num] = 9;
		chess_bot_black_pawn_max[file_num] = 0;
		file_num = (file_num + 1);
	}
	ChessBotMapPawns(side);
	ChessBotMapPawns(side.opponent);
	chess_pawn_white_files = 0;
	chess_pawn_black_files = 0;
	bit = 1;
	file_num = 1;
	while ((file_num <= 8))
	{
		if (chess_bot_white_pawns[file_num])
			chess_pawn_white_files = (chess_pawn_white_files + bit);
		if (chess_bot_black_pawns[file_num])
			chess_pawn_black_files = (chess_pawn_black_files + bit);
		bit = (bit * 2);
		file_num = (file_num + 1);
	}
	if ((side.bot_dir < 0))
	{
		chess_pawn_black = ChessBotPawnStructureTotal(side);
		chess_pawn_white = ChessBotPawnStructureTotal(side.opponent);
	}
	else
	{
		chess_pawn_white = ChessBotPawnStructureTotal(side);
		chess_pawn_black = ChessBotPawnStructureTotal(side.opponent);
	}
	chess_pawn_cache_key1[slot] = chess_pawn_key1;
	chess_pawn_cache_key2[slot] = chess_pawn_key2;
	chess_pawn_cache_white[slot] = chess_pawn_white;
	chess_pawn_cache_black[slot] = chess_pawn_black;
	chess_pawn_cache_white_files[slot] = chess_pawn_white_files;
	chess_pawn_cache_black_files[slot] = chess_pawn_black_files;
};

// 8 for a file clear of the rook's own pawns, 8 more if it is fully open.
float(float x, float own_files, float enemy_files) ChessBotRookFileScore =
{
	local float bit;

	bit = 1;
	while ((x > 1))
	{
		bit = (bit * 2);
		x = (x - 1);
	}
	if ((own_files & bit))
		return (0);
	if ((enemy_files & bit))
		return (8);
	return (16);
};

// Reach is counted from occupancy alone and ignores pins and attacked squares.
// Finding strictly legal moves here would dominate the cost of a position, and
// this still tells trapped pieces from active ones.
#define CHESS_REACH_RAY(link) \
	sq = from.link; \
	while (sq) \
	{ \
		target = sq.sq_piece; \
		if (target) \
		{ \
			if ((target.owner != side)) \
				reach = (reach + 1); \
			sq = world; \
		} \
		else \
		{ \
			reach = (reach + 1); \
			sq = sq.link; \
		} \
	}

#define CHESS_REACH_STEP(link) \
	sq = from.link; \
	if (sq) \
	{ \
		target = sq.sq_piece; \
		if (!target) \
			reach = (reach + 1); \
		else if ((target.owner != side)) \
			reach = (reach + 1); \
	}

#define CHESS_REACH_PAWN(link) \
	sq = from.link; \
	if (sq) \
	{ \
		target = sq.sq_piece; \
		if (target) \
		{ \
			if ((target.owner != side)) \
				reach = (reach + 1); \
		} \
	}

#define CHESS_SHIELD_PAWN(shield) \
	if (shield) \
	{ \
		target = shield.sq_piece; \
		if (target) \
		{ \
			if (((target.cs_type == CHESS_PAWN) && (target.owner == side))) \
				score = (score + 6); \
		} \
	}

// Scores what one side's pieces make of the position: reach, open files, king
// shelter and the bishop pair.
float(entity side, float own_files, float enemy_files) ChessBotActivityScore =
{
	local entity piece;
	local entity from;
	local entity sq;
	local entity target;
	local float piece_type;
	local float reach;
	local float bishops;
	local float score;

	score = 0;
	bishops = 0;
	piece = side.piece_first;
	while (piece)
	{
		from = piece.at;
		if (from)
		{
			piece_type = piece.cs_type;
			reach = 0;
			if ((piece_type == CHESS_PAWN))
			{
				if ((piece.piece_dir > 0))
				{
					sq = from.sq_n;
					if (!sq.sq_piece)
					{
						reach = 1;
						if ((from.sq_y == 2))
						{
							if (!sq.sq_n.sq_piece)
								reach = 2;
						}
					}
					CHESS_REACH_PAWN(sq_nw)
					CHESS_REACH_PAWN(sq_ne)
				}
				else
				{
					sq = from.sq_s;
					if (!sq.sq_piece)
					{
						reach = 1;
						if ((from.sq_y == 7))
						{
							if (!sq.sq_s.sq_piece)
								reach = 2;
						}
					}
					CHESS_REACH_PAWN(sq_sw)
					CHESS_REACH_PAWN(sq_se)
				}
				score = (score + (reach * 2));
			}
			else if ((piece_type == CHESS_KNIGHT))
			{
				CHESS_REACH_STEP(sq_k1)
				CHESS_REACH_STEP(sq_k2)
				CHESS_REACH_STEP(sq_k3)
				CHESS_REACH_STEP(sq_k4)
				CHESS_REACH_STEP(sq_k5)
				CHESS_REACH_STEP(sq_k6)
				CHESS_REACH_STEP(sq_k7)
				CHESS_REACH_STEP(sq_k8)
				score = (score + (reach * 3));
			}
			else if ((piece_type == CHESS_KING))
			{
				CHESS_REACH_STEP(sq_n)
				CHESS_REACH_STEP(sq_s)
				CHESS_REACH_STEP(sq_e)
				CHESS_REACH_STEP(sq_w)
				CHESS_REACH_STEP(sq_ne)
				CHESS_REACH_STEP(sq_nw)
				CHESS_REACH_STEP(sq_se)
				CHESS_REACH_STEP(sq_sw)
				score = (score + reach);
				if ((piece.cs_moved && ((from.sq_x == 3) || (from.sq_x == 7))))
					score = (score + 25);
				sq = from.sq_n;
				if ((piece.piece_dir < 0))
					sq = from.sq_s;
				if (sq)
				{
					CHESS_SHIELD_PAWN(sq)
					sq = sq.sq_w;
					CHESS_SHIELD_PAWN(sq)
					sq = from.sq_ne;
					if ((piece.piece_dir < 0))
						sq = from.sq_se;
					CHESS_SHIELD_PAWN(sq)
				}
			}
			else
			{
				if ((piece_type != CHESS_BISHOP))
				{
					CHESS_REACH_RAY(sq_n)
					CHESS_REACH_RAY(sq_s)
					CHESS_REACH_RAY(sq_e)
					CHESS_REACH_RAY(sq_w)
				}
				if ((piece_type != CHESS_ROOK))
				{
					CHESS_REACH_RAY(sq_ne)
					CHESS_REACH_RAY(sq_nw)
					CHESS_REACH_RAY(sq_se)
					CHESS_REACH_RAY(sq_sw)
				}
				if ((piece_type == CHESS_BISHOP))
				{
					bishops = (bishops + 1);
					score = (score + (reach * 3));
				}
				else if ((piece_type == CHESS_ROOK))
					score = ((score + ChessBotRookFileScore(from.sq_x, own_files, enemy_files)) + (reach * 2));
				else
					score = (score + reach);
			}
		}
		piece = piece.piece_next;
	}
	if ((bishops >= 2))
		score = (score + 25);
	return (score);
};

// Activity rarely moves the score further than this, so a position whose
// material and pawns already put it this far outside the window needs no more.
float CHESS_LAZY_MARGIN = 90;

float(entity node, float alpha, float beta) ChessBotEvaluate =
{
	local entity white;
	local entity black;
	local float score;
	local float king_center;
	local float direction;

	ChessBotLoadPawnStructure(node);
	direction = node.n_side.bot_dir;
	score = ((node.n_static + chess_pawn_white) - chess_pawn_black);
	king_center = (score * direction);
	if (((king_center - CHESS_LAZY_MARGIN) >= beta))
		return (king_center);
	if (((king_center + CHESS_LAZY_MARGIN) <= alpha))
		return (king_center);
	white = node.n_side;
	black = white.opponent;
	if ((direction < 0))
	{
		black = node.n_side;
		white = black.opponent;
	}
	// Kings belong in the centre once the heavy pieces are gone and away from
	// it before then.
	king_center = ((white.bot_king.at.sq_center - black.bot_king.at.sq_center) * 4);
	if (((node.n_white_material + node.n_black_material) > 2600))
		king_center = (0 - king_center);
	score = (score + king_center);
	score = (score + ChessBotActivityScore(white, chess_pawn_white_files, chess_pawn_black_files));
	score = (score - ChessBotActivityScore(black, chess_pawn_black_files, chess_pawn_white_files));
	return ((score * direction));
};

// ---------------------------------------------------------------------------
// Attacks
// ---------------------------------------------------------------------------

// The first piece met along a ray decides: a slider of the right kind attacks
// from anywhere on it, a king only from the first square.
#define CHESS_ATTACK_RAY(link, slider) \
	at_sq = target.link; \
	if (at_sq) \
	{ \
		piece = at_sq.sq_piece; \
		if (piece) \
		{ \
			if ((piece.owner == side)) \
			{ \
				piece_type = piece.cs_type; \
				if ((((piece_type == slider) || (piece_type == CHESS_QUEEN)) || (piece_type == CHESS_KING))) \
					return (TRUE); \
			} \
		} \
		else \
		{ \
			at_sq = at_sq.link; \
			while (at_sq) \
			{ \
				piece = at_sq.sq_piece; \
				if (piece) \
				{ \
					if ((piece.owner == side)) \
					{ \
						piece_type = piece.cs_type; \
						if (((piece_type == slider) || (piece_type == CHESS_QUEEN))) \
							return (TRUE); \
					} \
					at_sq = world; \
				} \
				else \
					at_sq = at_sq.link; \
			} \
		} \
	}

#define CHESS_ATTACK_JUMP(link, wanted) \
	at_sq = target.link; \
	if (at_sq) \
	{ \
		piece = at_sq.sq_piece; \
		if (piece) \
		{ \
			if (((piece.cs_type == wanted) && (piece.owner == side))) \
				return (TRUE); \
		} \
	}

float(entity target, entity side) ChessBotPawnAttacks =
{
	local entity at_sq;
	local entity piece;

	if ((side.bot_dir > 0))
	{
		CHESS_ATTACK_JUMP(sq_sw, CHESS_PAWN)
		CHESS_ATTACK_JUMP(sq_se, CHESS_PAWN)
	}
	else
	{
		CHESS_ATTACK_JUMP(sq_nw, CHESS_PAWN)
		CHESS_ATTACK_JUMP(sq_ne, CHESS_PAWN)
	}
	return (FALSE);
};

// Does this side attack the square?
float(entity target, entity side) ChessBotAttacks =
{
	local entity at_sq;
	local entity piece;
	local float piece_type;

	CHESS_ATTACK_RAY(sq_n, CHESS_ROOK)
	CHESS_ATTACK_RAY(sq_s, CHESS_ROOK)
	CHESS_ATTACK_RAY(sq_e, CHESS_ROOK)
	CHESS_ATTACK_RAY(sq_w, CHESS_ROOK)
	CHESS_ATTACK_RAY(sq_ne, CHESS_BISHOP)
	CHESS_ATTACK_RAY(sq_nw, CHESS_BISHOP)
	CHESS_ATTACK_RAY(sq_se, CHESS_BISHOP)
	CHESS_ATTACK_RAY(sq_sw, CHESS_BISHOP)
	CHESS_ATTACK_JUMP(sq_k1, CHESS_KNIGHT)
	CHESS_ATTACK_JUMP(sq_k2, CHESS_KNIGHT)
	CHESS_ATTACK_JUMP(sq_k3, CHESS_KNIGHT)
	CHESS_ATTACK_JUMP(sq_k4, CHESS_KNIGHT)
	CHESS_ATTACK_JUMP(sq_k5, CHESS_KNIGHT)
	CHESS_ATTACK_JUMP(sq_k6, CHESS_KNIGHT)
	CHESS_ATTACK_JUMP(sq_k7, CHESS_KNIGHT)
	CHESS_ATTACK_JUMP(sq_k8, CHESS_KNIGHT)
	return (ChessBotPawnAttacks(target, side));
};

#define CHESS_EXPOSED_RAY(link) \
	sq = king_at.link; \
	while (sq) \
	{ \
		piece = sq.sq_piece; \
		if (piece) \
		{ \
			if ((piece.owner != side)) \
				return (FALSE); \
			return (((piece.cs_type == slider) || (piece.cs_type == CHESS_QUEEN))); \
		} \
		sq = sq.link; \
	} \
	return (FALSE);

// A piece leaving a square can only expose its king along the line joining them,
// so when the king was not already in check that one ray decides legality.
float(entity king_at, entity left, entity side) ChessBotExposed =
{
	local entity sq;
	local entity piece;
	local float dx;
	local float dy;
	local float slider;

	dx = (left.sq_x - king_at.sq_x);
	dy = (left.sq_y - king_at.sq_y);
	slider = CHESS_ROOK;
	if ((dx == 0))
	{
		if ((dy > 0))
		{
			CHESS_EXPOSED_RAY(sq_n)
		}
		CHESS_EXPOSED_RAY(sq_s)
	}
	if ((dy == 0))
	{
		if ((dx > 0))
		{
			CHESS_EXPOSED_RAY(sq_e)
		}
		CHESS_EXPOSED_RAY(sq_w)
	}
	slider = CHESS_BISHOP;
	if ((dx == dy))
	{
		if ((dx > 0))
		{
			CHESS_EXPOSED_RAY(sq_ne)
		}
		CHESS_EXPOSED_RAY(sq_sw)
	}
	if (((dx + dy) == 0))
	{
		if ((dx > 0))
		{
			CHESS_EXPOSED_RAY(sq_se)
		}
		CHESS_EXPOSED_RAY(sq_nw)
	}
	return (FALSE);
};

float CHESS_MOVE_PROMOTION = 4096;

// The lists being filled, first to be searched first.
float chess_gen_list1;
float chess_gen_list2;
float chess_gen_list3;
float chess_gen_list4;

// Captures go in by the value of the victim. One that a more valuable piece
// makes goes last, since it may well lose material.
void(entity piece, entity victim, entity target) ChessBotPushCapture =
{
	local float move;
	local float victim_type;

	move = (piece.at.sq_index + (target.sq_index * BOT_MOVE_TO));
	victim_type = victim.cs_type;
	if ((piece.cs_type == CHESS_PAWN))
	{
		if (((target.sq_y == 8) || (target.sq_y == 1)))
		{
			BOT_PUSH(chess_gen_list4, (move + CHESS_MOVE_PROMOTION))
			BOT_PUSH(chess_gen_list4, (move + (CHESS_MOVE_PROMOTION * 2)))
			BOT_PUSH(chess_gen_list4, (move + (CHESS_MOVE_PROMOTION * 3)))
			BOT_PUSH(chess_gen_list1, move)
			return;
		}
	}
	if ((victim_type == CHESS_QUEEN))
	{
		BOT_PUSH(chess_gen_list1, move)
		return;
	}
	if (((piece.cs_material > (victim.cs_material + 50)) && (victim_type != CHESS_PAWN)))
	{
		BOT_PUSH(chess_gen_list4, move)
		return;
	}
	if ((victim_type == CHESS_ROOK))
	{
		BOT_PUSH(chess_gen_list1, move)
		return;
	}
	if ((victim_type == CHESS_PAWN))
	{
		if ((piece.cs_type == CHESS_PAWN))
		{
			BOT_PUSH(chess_gen_list3, move)
			return;
		}
		BOT_PUSH(chess_gen_list4, move)
		return;
	}
	BOT_PUSH(chess_gen_list2, move)
};

#define CHESS_CAPTURE_RAY(link) \
	sq = from.link; \
	while (sq) \
	{ \
		target = sq.sq_piece; \
		if (target) \
		{ \
			if ((target.owner != side)) \
				ChessBotPushCapture(piece, target, sq); \
			sq = world; \
		} \
		else \
			sq = sq.link; \
	}

#define CHESS_CAPTURE_STEP(link) \
	sq = from.link; \
	if (sq) \
	{ \
		target = sq.sq_piece; \
		if (target) \
		{ \
			if ((target.owner != side)) \
				ChessBotPushCapture(piece, target, sq); \
		} \
	}

#define CHESS_CAPTURE_PAWN(link) \
	sq = from.link; \
	if (sq) \
	{ \
		target = sq.sq_piece; \
		if (target) \
		{ \
			if ((target.owner != side)) \
				ChessBotPushCapture(piece, target, sq); \
		} \
		else if ((sq == node.n_ep)) \
		{ \
			BOT_PUSH(chess_gen_list3, (from.sq_index + (sq.sq_index * BOT_MOVE_TO))) \
		} \
	}

// Lists every capture and every promotion to a queen.
void(entity node) ChessBotListCaptures =
{
	local entity side;
	local entity piece;
	local entity from;
	local entity sq;
	local entity target;
	local float piece_type;

	chess_gen_list1 = 0;
	chess_gen_list2 = 0;
	chess_gen_list3 = 0;
	chess_gen_list4 = 0;
	side = node.n_side;
	piece = side.piece_first;
	while (piece)
	{
		from = piece.at;
		if (from)
		{
			piece_type = piece.cs_type;
			if ((piece_type == CHESS_PAWN))
			{
				if ((piece.piece_dir > 0))
				{
					CHESS_CAPTURE_PAWN(sq_ne)
					CHESS_CAPTURE_PAWN(sq_nw)
					sq = from.sq_n;
				}
				else
				{
					CHESS_CAPTURE_PAWN(sq_se)
					CHESS_CAPTURE_PAWN(sq_sw)
					sq = from.sq_s;
				}
				if (((sq.sq_y == 8) || (sq.sq_y == 1)))
				{
					if (!sq.sq_piece)
					{
						BOT_PUSH(chess_gen_list1, (from.sq_index + (sq.sq_index * BOT_MOVE_TO)))
						BOT_PUSH(chess_gen_list4, ((from.sq_index + (sq.sq_index * BOT_MOVE_TO)) + (CHESS_MOVE_PROMOTION * 3)))
					}
				}
			}
			else if ((piece_type == CHESS_KNIGHT))
			{
				CHESS_CAPTURE_STEP(sq_k1)
				CHESS_CAPTURE_STEP(sq_k2)
				CHESS_CAPTURE_STEP(sq_k3)
				CHESS_CAPTURE_STEP(sq_k4)
				CHESS_CAPTURE_STEP(sq_k5)
				CHESS_CAPTURE_STEP(sq_k6)
				CHESS_CAPTURE_STEP(sq_k7)
				CHESS_CAPTURE_STEP(sq_k8)
			}
			else if ((piece_type == CHESS_KING))
			{
				CHESS_CAPTURE_STEP(sq_n)
				CHESS_CAPTURE_STEP(sq_s)
				CHESS_CAPTURE_STEP(sq_e)
				CHESS_CAPTURE_STEP(sq_w)
				CHESS_CAPTURE_STEP(sq_ne)
				CHESS_CAPTURE_STEP(sq_nw)
				CHESS_CAPTURE_STEP(sq_se)
				CHESS_CAPTURE_STEP(sq_sw)
			}
			else
			{
				if ((piece_type != CHESS_BISHOP))
				{
					CHESS_CAPTURE_RAY(sq_n)
					CHESS_CAPTURE_RAY(sq_s)
					CHESS_CAPTURE_RAY(sq_e)
					CHESS_CAPTURE_RAY(sq_w)
				}
				if ((piece_type != CHESS_ROOK))
				{
					CHESS_CAPTURE_RAY(sq_ne)
					CHESS_CAPTURE_RAY(sq_nw)
					CHESS_CAPTURE_RAY(sq_se)
					CHESS_CAPTURE_RAY(sq_sw)
				}
			}
		}
		piece = piece.piece_next;
	}
};

// Quiet moves: killers first, then moves that have caused cutoffs before.
#define CHESS_QUIET(hist) \
	move = (from_index + (sq.sq_index * BOT_MOVE_TO)); \
	if (((move == killer1) || (move == killer2))) \
	{ \
		BOT_PUSH(chess_gen_list1, move) \
	} \
	else if ((sq.hist > 0)) \
	{ \
		BOT_PUSH(chess_gen_list2, move) \
	} \
	else \
	{ \
		BOT_PUSH(chess_gen_list3, move) \
	}

#define CHESS_QUIET_STEP(link, hist) \
	sq = from.link; \
	if (sq) \
	{ \
		if (!sq.sq_piece) \
		{ \
			CHESS_QUIET(hist) \
		} \
	}

#define CHESS_QUIET_RAY(link, hist) \
	sq = from.link; \
	while (sq) \
	{ \
		if (sq.sq_piece) \
			sq = world; \
		else \
		{ \
			CHESS_QUIET(hist) \
			sq = sq.link; \
		} \
	}

// Castling is legal when neither piece has moved, nothing stands between them
// and the king neither starts, passes nor lands on an attacked square.
void(entity node, entity king) ChessBotListCastling =
{
	local entity from;
	local entity rook;
	local entity enemy;

	if ((king.cs_moved || node.n_check))
		return;
	from = king.at;
	if ((from.sq_x != 5))
		return;
	enemy = node.n_side.opponent;
	if ((!from.sq_e.sq_piece && !from.sq_e.sq_e.sq_piece))
	{
		rook = from.sq_e.sq_e.sq_e.sq_piece;
		if (rook)
		{
			if ((((rook.cs_type == CHESS_ROOK) && !rook.cs_moved) && (rook.owner == king.owner)))
			{
				if (!ChessBotAttacks(from.sq_e, enemy))
				{
					BOT_PUSH(chess_gen_list2, (from.sq_index + (from.sq_e.sq_e.sq_index * BOT_MOVE_TO)))
				}
			}
		}
	}
	if (((!from.sq_w.sq_piece && !from.sq_w.sq_w.sq_piece) && !from.sq_w.sq_w.sq_w.sq_piece))
	{
		rook = from.sq_w.sq_w.sq_w.sq_w.sq_piece;
		if (rook)
		{
			if ((((rook.cs_type == CHESS_ROOK) && !rook.cs_moved) && (rook.owner == king.owner)))
			{
				if (!ChessBotAttacks(from.sq_w, enemy))
				{
					BOT_PUSH(chess_gen_list2, (from.sq_index + (from.sq_w.sq_w.sq_index * BOT_MOVE_TO)))
				}
			}
		}
	}
};

void(entity node) ChessBotListQuiets =
{
	local entity piece;
	local entity from;
	local entity sq;
	local float piece_type;
	local float from_index;
	local float move;
	local float killer1;
	local float killer2;

	chess_gen_list1 = 0;
	chess_gen_list2 = 0;
	chess_gen_list3 = 0;
	killer1 = node.n_killer1;
	killer2 = node.n_killer2;
	piece = node.n_side.piece_first;
	while (piece)
	{
		from = piece.at;
		if (from)
		{
			from_index = from.sq_index;
			piece_type = piece.cs_type;
			if ((piece_type == CHESS_PAWN))
			{
				if ((piece.piece_dir > 0))
				{
					sq = from.sq_n;
					if (!sq.sq_piece)
					{
						if ((sq.sq_y == 8))
						{
							move = ((from_index + (sq.sq_index * BOT_MOVE_TO)) + CHESS_MOVE_PROMOTION);
							BOT_PUSH(chess_gen_list3, move)
							BOT_PUSH(chess_gen_list3, (move + CHESS_MOVE_PROMOTION))
						}
						else
						{
							CHESS_QUIET(sq_hist1)
							if ((sq.sq_y == 3))
							{
								sq = sq.sq_n;
								if (!sq.sq_piece)
								{
									CHESS_QUIET(sq_hist1)
								}
							}
						}
					}
				}
				else
				{
					sq = from.sq_s;
					if (!sq.sq_piece)
					{
						if ((sq.sq_y == 1))
						{
							move = ((from_index + (sq.sq_index * BOT_MOVE_TO)) + CHESS_MOVE_PROMOTION);
							BOT_PUSH(chess_gen_list3, move)
							BOT_PUSH(chess_gen_list3, (move + CHESS_MOVE_PROMOTION))
						}
						else
						{
							CHESS_QUIET(sq_hist1)
							if ((sq.sq_y == 6))
							{
								sq = sq.sq_s;
								if (!sq.sq_piece)
								{
									CHESS_QUIET(sq_hist1)
								}
							}
						}
					}
				}
			}
			else if ((piece_type == CHESS_KNIGHT))
			{
				CHESS_QUIET_STEP(sq_k1, sq_hist2)
				CHESS_QUIET_STEP(sq_k2, sq_hist2)
				CHESS_QUIET_STEP(sq_k3, sq_hist2)
				CHESS_QUIET_STEP(sq_k4, sq_hist2)
				CHESS_QUIET_STEP(sq_k5, sq_hist2)
				CHESS_QUIET_STEP(sq_k6, sq_hist2)
				CHESS_QUIET_STEP(sq_k7, sq_hist2)
				CHESS_QUIET_STEP(sq_k8, sq_hist2)
			}
			else if ((piece_type == CHESS_BISHOP))
			{
				CHESS_QUIET_RAY(sq_ne, sq_hist3)
				CHESS_QUIET_RAY(sq_nw, sq_hist3)
				CHESS_QUIET_RAY(sq_se, sq_hist3)
				CHESS_QUIET_RAY(sq_sw, sq_hist3)
			}
			else if ((piece_type == CHESS_ROOK))
			{
				CHESS_QUIET_RAY(sq_n, sq_hist4)
				CHESS_QUIET_RAY(sq_s, sq_hist4)
				CHESS_QUIET_RAY(sq_e, sq_hist4)
				CHESS_QUIET_RAY(sq_w, sq_hist4)
			}
			else if ((piece_type == CHESS_QUEEN))
			{
				CHESS_QUIET_RAY(sq_n, sq_hist5)
				CHESS_QUIET_RAY(sq_s, sq_hist5)
				CHESS_QUIET_RAY(sq_e, sq_hist5)
				CHESS_QUIET_RAY(sq_w, sq_hist5)
				CHESS_QUIET_RAY(sq_ne, sq_hist5)
				CHESS_QUIET_RAY(sq_nw, sq_hist5)
				CHESS_QUIET_RAY(sq_se, sq_hist5)
				CHESS_QUIET_RAY(sq_sw, sq_hist5)
			}
			else
			{
				CHESS_QUIET_STEP(sq_n, sq_hist6)
				CHESS_QUIET_STEP(sq_s, sq_hist6)
				CHESS_QUIET_STEP(sq_e, sq_hist6)
				CHESS_QUIET_STEP(sq_w, sq_hist6)
				CHESS_QUIET_STEP(sq_ne, sq_hist6)
				CHESS_QUIET_STEP(sq_nw, sq_hist6)
				CHESS_QUIET_STEP(sq_se, sq_hist6)
				CHESS_QUIET_STEP(sq_sw, sq_hist6)
				ChessBotListCastling(node, piece);
			}
		}
		piece = piece.piece_next;
	}
};

// Makes a pseudo-legal move on the squares and fills in the next ply's node.
// Returns FALSE, with the move already taken back, if it leaves the king in check.
float(entity node, float move) ChessBotMakeMove =
{
	local entity next;
	local entity side;
	local entity enemy;
	local entity piece;
	local entity from;
	local entity target;
	local entity captured;
	local entity captured_at;
	local entity rook;
	local entity rook_from;
	local entity rook_to;
	local float promotion;
	local float to_index;
	local float piece_type;
	local float direction;
	local float full_test;
	local float reversible;
	local float pawn_from1;
	local float pawn_from2;
	local float key1;
	local float key2;
	local float score;
	local float legal;

	node.n_move = move;
	promotion = floor((move / CHESS_MOVE_PROMOTION));
	move = (move - (promotion * CHESS_MOVE_PROMOTION));
	to_index = floor((move / BOT_MOVE_TO));
	from = bot_square[(move - (to_index * BOT_MOVE_TO))];
	target = bot_square[to_index];
	next = node.n_next;
	side = node.n_side;
	enemy = side.opponent;
	piece = from.sq_piece;
	piece_type = piece.cs_type;
	direction = piece.piece_dir;
	captured = target.sq_piece;
	captured_at = target;
	rook = world;
	full_test = node.n_check;
	reversible = (node.n_reversible + 1);
	next.n_ep = world;
	node.n_move_quiet = !captured;
	if ((piece_type == CHESS_PAWN))
	{
		reversible = 0;
		if (((target.sq_y == 8) || (target.sq_y == 1)))
			node.n_move_quiet = FALSE;
		if (!captured)
		{
			if ((target.sq_x != from.sq_x))
			{
				// En passant clears two squares, so test the king in full.
				if ((direction > 0))
					captured_at = target.sq_s;
				else
					captured_at = target.sq_n;
				captured = captured_at.sq_piece;
				full_test = TRUE;
				node.n_move_quiet = FALSE;
			}
			else if ((fabs((target.sq_y - from.sq_y)) == 2))
				next.n_ep = ChessBotEnPassantSquare(target, direction);
		}
	}
	else if ((piece_type == CHESS_KING))
	{
		full_test = TRUE;
		if (((target.sq_x - from.sq_x) == 2))
		{
			rook_from = target.sq_e;
			rook_to = target.sq_w;
			rook = rook_from.sq_piece;
		}
		else if (((from.sq_x - target.sq_x) == 2))
		{
			rook_from = target.sq_w.sq_w;
			rook_to = target.sq_e;
			rook = rook_from.sq_piece;
		}
	}
	if (captured)
	{
		captured_at.sq_piece = world;
		captured.at = world;
		reversible = 0;
	}
	from.sq_piece = world;
	target.sq_piece = piece;
	piece.at = target;
	if (rook)
	{
		rook_from.sq_piece = world;
		rook_to.sq_piece = rook;
		rook.at = rook_to;
	}
	if (full_test)
		legal = !ChessBotAttacks(side.bot_king.at, enemy);
	else
		legal = !ChessBotExposed(side.bot_king.at, from, enemy);
	if (!legal)
	{
		target.sq_piece = world;
		from.sq_piece = piece;
		piece.at = from;
		if (captured)
		{
			captured_at.sq_piece = captured;
			captured.at = captured_at;
		}
		if (rook)
		{
			rook_to.sq_piece = world;
			rook_from.sq_piece = rook;
			rook.at = rook_from;
		}
		return (FALSE);
	}
	node.n_piece = piece;
	node.n_from = from;
	node.n_to = target;
	node.n_captured = captured;
	node.n_captured_at = captured_at;
	node.n_rook = rook;
	node.n_rook_from = rook_from;
	node.n_rook_to = rook_to;
	node.n_old_type = piece_type;
	node.n_old_moved = piece.cs_moved;
	node.n_old_code = piece.cs_code;
	node.n_old_value = piece.cs_value;
	node.n_old_material = piece.cs_material;

	next.n_side = enemy;
	next.n_reversible = reversible;
	next.n_white_material = node.n_white_material;
	next.n_black_material = node.n_black_material;
	pawn_from1 = 0;
	pawn_from2 = 0;
	key1 = (piece.cs_code * from.sq_key1);
	key2 = (piece.cs_code * from.sq_key2);
	if ((piece_type == CHESS_PAWN))
	{
		pawn_from1 = key1;
		pawn_from2 = key2;
	}
	score = (node.n_static - (piece.cs_value * direction));
	key1 = (node.n_key1 - key1);
	key2 = (node.n_key2 - key2);
	if (((piece_type == CHESS_PAWN) && ((target.sq_y == 8) || (target.sq_y == 1))))
	{
		if ((promotion == 0)) piece_type = CHESS_QUEEN;
		else if ((promotion == 1)) piece_type = CHESS_ROOK;
		else if ((promotion == 2)) piece_type = CHESS_BISHOP;
		else piece_type = CHESS_KNIGHT;
		piece.cs_type = piece_type;
		piece.cs_moved = TRUE;
		piece.cs_code = ChessBotKeyCode(piece);
		piece.cs_material = ChessBotTypeMaterial(piece_type);
		if ((direction > 0))
			next.n_white_material = (next.n_white_material + piece.cs_material);
		else
			next.n_black_material = (next.n_black_material + piece.cs_material);
	}
	else if (!piece.cs_moved)
	{
		if (((piece_type == CHESS_KING) || (piece_type == CHESS_ROOK)))
		{
			piece.cs_moved = TRUE;
			piece.cs_code = ChessBotKeyCode(piece);
		}
	}
	piece.cs_value = ChessBotSquareValue(piece_type, direction, target);
	score = (score + (piece.cs_value * direction));
	key1 = (key1 + (piece.cs_code * target.sq_key1));
	key2 = (key2 + (piece.cs_code * target.sq_key2));
	if ((piece_type == CHESS_PAWN))
	{
		pawn_from1 = (pawn_from1 - (piece.cs_code * target.sq_key1));
		pawn_from2 = (pawn_from2 - (piece.cs_code * target.sq_key2));
	}
	if (captured)
	{
		score = (score + (captured.cs_value * direction));
		key1 = (key1 - (captured.cs_code * captured_at.sq_key1));
		key2 = (key2 - (captured.cs_code * captured_at.sq_key2));
		if ((captured.cs_type == CHESS_PAWN))
		{
			pawn_from1 = (pawn_from1 + (captured.cs_code * captured_at.sq_key1));
			pawn_from2 = (pawn_from2 + (captured.cs_code * captured_at.sq_key2));
		}
		else if ((direction > 0))
			next.n_black_material = (next.n_black_material - captured.cs_material);
		else
			next.n_white_material = (next.n_white_material - captured.cs_material);
	}
	if (rook)
	{
		key1 = (key1 - (rook.cs_code * rook_from.sq_key1));
		key2 = (key2 - (rook.cs_code * rook_from.sq_key2));
		rook.cs_moved = TRUE;
		rook.cs_code = ChessBotKeyCode(rook);
		key1 = (key1 + (rook.cs_code * rook_to.sq_key1));
		key2 = (key2 + (rook.cs_code * rook_to.sq_key2));
	}
	next.n_static = score;
	next.n_key1 = key1;
	next.n_key2 = key2;
	next.n_pawn_key1 = (node.n_pawn_key1 - pawn_from1);
	next.n_pawn_key2 = (node.n_pawn_key2 - pawn_from2);
	ChessBotBuildHash(next);
	return (TRUE);
};

void(entity node) ChessBotTakeBack =
{
	local entity piece;
	local entity from;
	local entity target;
	local entity captured;
	local entity rook;

	piece = node.n_piece;
	from = node.n_from;
	target = node.n_to;
	target.sq_piece = world;
	from.sq_piece = piece;
	piece.at = from;
	piece.cs_type = node.n_old_type;
	piece.cs_moved = node.n_old_moved;
	piece.cs_code = node.n_old_code;
	piece.cs_value = node.n_old_value;
	piece.cs_material = node.n_old_material;
	captured = node.n_captured;
	if (captured)
	{
		target = node.n_captured_at;
		target.sq_piece = captured;
		captured.at = target;
	}
	rook = node.n_rook;
	if (rook)
	{
		target = node.n_rook_to;
		target.sq_piece = world;
		target = node.n_rook_from;
		target.sq_piece = rook;
		rook.at = target;
		rook.cs_moved = FALSE;	// or castling would not have been possible
		rook.cs_code = ChessBotKeyCode(rook);
	}
};

// Can this move, remembered from another position, be made here? Being wrong
// about a hash collision must never put an impossible move on the squares.
float(entity node, float move) ChessBotMovePossible =
{
	local entity piece;
	local entity from;
	local entity target;
	local entity sq;
	local float promotion;
	local float to_index;
	local float dx;
	local float dy;
	local float piece_type;

	promotion = floor((move / CHESS_MOVE_PROMOTION));
	move = (move - (promotion * CHESS_MOVE_PROMOTION));
	to_index = floor((move / BOT_MOVE_TO));
	from = bot_square[(move - (to_index * BOT_MOVE_TO))];
	piece = from.sq_piece;
	if (!piece)
		return (FALSE);
	if ((piece.owner != node.n_side))
		return (FALSE);
	target = bot_square[to_index];
	piece_type = piece.cs_type;
	dx = (target.sq_x - from.sq_x);
	dy = (target.sq_y - from.sq_y);
	if (target.sq_piece)
	{
		if ((target.sq_piece.owner == node.n_side))
			return (FALSE);
		if ((target.sq_piece.cs_type == CHESS_KING))
			return (FALSE);
	}
	if ((piece_type == CHESS_PAWN))
	{
		if ((promotion && ((target.sq_y != 8) && (target.sq_y != 1))))
			return (FALSE);
		dy = (dy * piece.piece_dir);
		if ((dx == 0))
		{
			if (target.sq_piece)
				return (FALSE);
			if ((dy == 1))
				return (TRUE);
			if ((dy != 2))
				return (FALSE);
			if ((piece.piece_dir > 0))
				return (((from.sq_y == 2) && !from.sq_n.sq_piece));
			return (((from.sq_y == 7) && !from.sq_s.sq_piece));
		}
		if (((dy != 1) || (fabs(dx) != 1)))
			return (FALSE);
		return (((target.sq_piece != world) || (target == node.n_ep)));
	}
	if (promotion)
		return (FALSE);
	if ((piece_type == CHESS_KNIGHT))
		return (((fabs(dx) * fabs(dy)) == 2));
	if ((piece_type == CHESS_KING))
	{
		if (((fabs(dx) <= 1) && (fabs(dy) <= 1)))
			return (TRUE);
		// Castling is left to the generator.
		return (FALSE);
	}
	if (((dx != 0) && (dy != 0)))
	{
		if ((piece_type == CHESS_ROOK))
			return (FALSE);
		if ((fabs(dx) != fabs(dy)))
			return (FALSE);
	}
	else if ((piece_type == CHESS_BISHOP))
		return (FALSE);
	sq = from;
	while (sq)
	{
		if ((dx > 0))
		{
			if ((dy > 0)) sq = sq.sq_ne;
			else if ((dy < 0)) sq = sq.sq_se;
			else sq = sq.sq_e;
		}
		else if ((dx < 0))
		{
			if ((dy > 0)) sq = sq.sq_nw;
			else if ((dy < 0)) sq = sq.sq_sw;
			else sq = sq.sq_w;
		}
		else if ((dy > 0)) sq = sq.sq_n;
		else sq = sq.sq_s;
		if ((sq == target))
			return (TRUE);
		if (sq.sq_piece)
			return (FALSE);
	}
	return (FALSE);
};

// ---------------------------------------------------------------------------
// The search
// ---------------------------------------------------------------------------

// Where a node is in its moves.
float CHESS_STAGE_HASH = 0;
float CHESS_STAGE_LIST_CAPTURES = 1;
float CHESS_STAGE_CAPTURES = 2;
float CHESS_STAGE_QUIETS = 3;

#define CHESS_POP(list) \
	if (list) \
	{ \
		move = bot_move_stack[list]; \
		link = floor((move / BOT_MOVE_LINK)); \
		list = link; \
		move = (move - (link * BOT_MOVE_LINK)); \
		if ((move != node.n_hash_move)) \
			return (move); \
		return (ChessBotNextMove(node)); \
	}

// Hands out a node's moves in the order they should be searched, 0 at the end.
// Moves are listed only when needed, as most nodes are cut off before that.
float(entity node) ChessBotNextMove =
{
	local float move;
	local float link;
	local float stage;

	if ((node.n_ply == 0))
	{
		if ((bot_root_index > bot_root_count))
			return (0);
		move = bot_move_stack[bot_root_index];
		bot_root_index = (bot_root_index + 1);
		return (move);
	}
	stage = node.n_stage;
	if ((stage == CHESS_STAGE_HASH))
	{
		stage = CHESS_STAGE_LIST_CAPTURES;
		node.n_stage = stage;
		move = node.n_hash_move;
		if (move)
		{
			if (ChessBotMovePossible(node, move))
				return (move);
			node.n_hash_move = 0;
		}
	}
	if ((stage == CHESS_STAGE_LIST_CAPTURES))
	{
		ChessBotListCaptures(node);
		node.n_list1 = chess_gen_list1;
		node.n_list2 = chess_gen_list2;
		node.n_list3 = chess_gen_list3;
		node.n_list4 = chess_gen_list4;
		stage = CHESS_STAGE_CAPTURES;
		node.n_stage = stage;
	}
	CHESS_POP(node.n_list1)
	CHESS_POP(node.n_list2)
	CHESS_POP(node.n_list3)
	if (((stage == CHESS_STAGE_CAPTURES) && node.n_list4))
	{
		CHESS_POP(node.n_list4)
	}
	if (((stage == CHESS_STAGE_QUIETS) || !node.n_quiet_ok))
		return (0);
	ChessBotListQuiets(node);
	node.n_stage = CHESS_STAGE_QUIETS;
	node.n_list1 = chess_gen_list1;
	node.n_list2 = chess_gen_list2;
	node.n_list3 = chess_gen_list3;
	CHESS_POP(node.n_list1)
	CHESS_POP(node.n_list2)
	CHESS_POP(node.n_list3)
	return (0);
};

void(entity node) ChessBotRewardQuiet =
{
	local entity target;
	local float bonus;
	local float piece_type;

	if ((node.n_killer1 != node.n_move))
	{
		node.n_killer2 = node.n_killer1;
		node.n_killer1 = node.n_move;
	}
	target = node.n_to;
	piece_type = node.n_old_type;
	bonus = 1;
	if ((piece_type == CHESS_PAWN)) target.sq_hist1 = bonus;
	else if ((piece_type == CHESS_KNIGHT)) target.sq_hist2 = bonus;
	else if ((piece_type == CHESS_BISHOP)) target.sq_hist3 = bonus;
	else if ((piece_type == CHESS_ROOK)) target.sq_hist4 = bonus;
	else if ((piece_type == CHESS_QUEEN)) target.sq_hist5 = bonus;
	else target.sq_hist6 = bonus;
};

// Opens a position. Returns TRUE if it is settled at once, with the score in
// bot_value, and FALSE if its moves have to be searched.
float(entity node) ChessBotEnterNode =
{
	local entity side;
	local float in_check;
	local float depth;
	local float score;

	node.n_best = (0 - BOT_INFINITY);
	node.n_best_move = 0;
	node.n_hash_move = 0;
	node.n_count = 0;
	node.n_quiets = 0;
	node.n_stage = CHESS_STAGE_HASH;
	node.n_quiet_ok = TRUE;
	node.n_stack = bot_move_top;
	node.n_first_alpha = node.n_alpha;
	side = node.n_side;
	if ((node.n_ply == 0))
	{
		node.n_check = ChessBotAttacks(side.bot_king.at, side.opponent);
		return (FALSE);
	}
	if (ChessBotRepeated(node))
	{
		bot_value = 0;
		return (TRUE);
	}
	if ((node.n_ply >= BOT_MAX_PLY))
	{
		bot_value = ChessBotEvaluate(node, node.n_alpha, node.n_beta);
		return (TRUE);
	}
	in_check = FALSE;
	if (!node.n_null)
		in_check = ChessBotAttacks(side.bot_king.at, side.opponent);
	node.n_check = in_check;
	depth = node.n_depth;
	// Never stop while in check at the horizon, as long as it stays close.
	if (((in_check && (depth >= 0)) && (node.n_ply < (chess_bot_iteration_depth * 2))))
	{
		depth = (depth + 1);
		node.n_depth = depth;
	}
	if ((depth <= 0))
	{
		// Follow captures until the position is quiet, so that no score is
		// taken in the middle of an exchange. Either side may stop capturing.
		if ((!in_check || ((0 - depth) >= chess_qdepth)))
		{
			score = ChessBotEvaluate(node, node.n_alpha, node.n_beta);
			if (((score >= node.n_beta) || ((0 - depth) >= chess_qdepth)))
			{
				bot_value = score;
				return (TRUE);
			}
			node.n_best = score;
			if ((score > node.n_alpha))
				node.n_alpha = score;
			node.n_quiet_ok = FALSE;
			node.n_stage = CHESS_STAGE_LIST_CAPTURES;
		}
		return (FALSE);
	}
	if (BotProbeHash(node))
		return (TRUE);
	return (FALSE);
};

// Is a capture at the horizon not worth following? True when even the captured
// piece cannot lift the score to alpha, or a pawn recaptures at a profit.
float(entity node, float move) ChessBotPointlessCapture =
{
	local entity from;
	local entity target;
	local entity piece;
	local entity victim;
	local float to_index;

	if ((move >= CHESS_MOVE_PROMOTION))
		return (TRUE);
	to_index = floor((move / BOT_MOVE_TO));
	target = bot_square[to_index];
	victim = target.sq_piece;
	if (!victim)
		return (FALSE);
	if ((((node.n_best + victim.cs_value) + 150) <= node.n_alpha))
		return (TRUE);
	from = bot_square[(move - (to_index * BOT_MOVE_TO))];
	piece = from.sq_piece;
	if (((piece.cs_material > (victim.cs_material + 50)) && (piece.cs_type != CHESS_KING)))
		return (ChessBotAttacks(target, node.n_side.opponent));
	return (FALSE);
};

// Has the last say on a root move's score: positions the game has already been
// through cost a little, and weak levels misjudge.
float(entity node, float score) ChessBotJudgeRootMove =
{
	if ((fabs(score) < (BOT_MATE - 1000)))
	{
		if ((node.n_next.n_reversible >= 4))
			score = (score - (ChessBotGameOccurrences(node.n_next) * 30));
	}
	if (chess_noise)
		score = (score + floor((random() * chess_noise)));
	return (score);
};

// Runs the search until it has looked at work_end positions or finished the
// current iteration. Returns TRUE when the iteration is finished.
float(float work_end) ChessBotRunSearch =
{
	local entity node;
	local entity next;
	local float state;
	local float value;
	local float move;
	local float redo;
	local float depth;
	local float score;

	node = bot_node_now;
	state = bot_state;
	while (TRUE)
	{
		if ((state == BOT_STATE_ENTER))
		{
			if ((chess_bot_nodes >= work_end))
			{
				bot_node_now = node;
				bot_state = state;
				return (FALSE);
			}
			chess_bot_nodes = (chess_bot_nodes + 1);
			state = BOT_STATE_NEXT;
			if (ChessBotEnterNode(node))
				state = BOT_STATE_LEAVE;
			else
			{
				depth = node.n_depth;
				if (((depth > 0) && !node.n_check))
				{
					if (((node.n_beta - node.n_alpha) == 1))
					{
						score = (node.n_static * node.n_side.bot_dir);
						if ((node.n_side.bot_dir > 0))
							value = node.n_white_material;
						else
							value = node.n_black_material;
						if ((((depth >= 2) && !node.n_null) && ((score >= node.n_beta) && (value > 0))))
						{
							// If passing still beats beta, a real move will too.
							next = node.n_next;
							next.n_side = node.n_side.opponent;
							next.n_ep = world;
							next.n_reversible = 0;
							next.n_static = node.n_static;
							next.n_white_material = node.n_white_material;
							next.n_black_material = node.n_black_material;
							next.n_key1 = node.n_key1;
							next.n_key2 = node.n_key2;
							next.n_pawn_key1 = node.n_pawn_key1;
							next.n_pawn_key2 = node.n_pawn_key2;
							ChessBotBuildHash(next);
							next.n_null = TRUE;
							next.n_depth = (depth - 3);
							if ((next.n_depth < 0))
								next.n_depth = 0;
							next.n_alpha = (0 - node.n_beta);
							next.n_beta = (1 - node.n_beta);
							node.n_redo = BOT_REDO_NULL;
							node = next;
							state = BOT_STATE_ENTER;
						}
						else if (((depth == 1) && ((score + 250) <= node.n_alpha)))
						{
							// One quiet move will not make up this much.
							node.n_quiet_ok = FALSE;
							node.n_best = (score + 250);
						}
					}
				}
			}
		}
		else if ((state == BOT_STATE_NEXT))
		{
			move = ChessBotNextMove(node);
			depth = node.n_depth;
			if (!move)
			{
				value = node.n_best;
				if (((node.n_count == 0) && node.n_quiet_ok))
				{
					value = 0;
					if (node.n_check)
						value = (node.n_ply - BOT_MATE);
				}
				bot_move_top = node.n_stack;
				if (((depth > 0) && (node.n_ply > 0)))
					BotStoreHash(node, value);
				bot_value = value;
				state = BOT_STATE_LEAVE;
			}
			else
			{
				redo = FALSE;
				if (((depth <= 0) && !node.n_check))
					redo = ChessBotPointlessCapture(node, move);
				if (!redo)
				{
					if (ChessBotMakeMove(node, move))
					{
						next = node.n_next;
						next.n_null = FALSE;
						node.n_count = (node.n_count + 1);
						depth = (depth - 1);
						next.n_beta = (0 - node.n_alpha);
						next.n_alpha = (0 - node.n_beta);
						redo = BOT_REDO_FULL;
						if (((node.n_count > 1) && (depth >= 0)))
						{
							if ((node.n_ply == 0))
							{
								if (!chess_noise)
								{
									redo = BOT_REDO_WINDOW;
									next.n_alpha = (next.n_beta - 1);
								}
							}
							else if (((node.n_beta - node.n_alpha) > 1))
							{
								redo = BOT_REDO_WINDOW;
								next.n_alpha = (next.n_beta - 1);
							}
							if ((node.n_move_quiet && !node.n_check))
							{
								node.n_quiets = (node.n_quiets + 1);
								if (((depth >= 2) && (node.n_quiets > 3)))
								{
									if (!chess_noise)
									{
										redo = BOT_REDO_DEPTH;
										next.n_alpha = (next.n_beta - 1);
										depth = (depth - 1);
									}
								}
							}
						}
						next.n_depth = depth;
						node.n_redo = redo;
						node = next;
						state = BOT_STATE_ENTER;
					}
				}
			}
		}
		else
		{
			// bot_value is the score of node, whose parent takes it up.
			value = (0 - bot_value);
			if ((node.n_ply == 0))
			{
				bot_node_now = node;
				bot_state = state;
				return (TRUE);
			}
			next = node;
			node = node.n_prev;
			redo = node.n_redo;
			state = BOT_STATE_NEXT;
			if ((redo == BOT_REDO_NULL))
			{
				if ((value >= node.n_beta))
				{
					bot_move_top = node.n_stack;
					// A mate found by passing is not a real one.
					if ((value > (BOT_MATE - 1000)))
						value = node.n_beta;
					bot_value = value;
					state = BOT_STATE_LEAVE;
				}
			}
			else if (((redo != BOT_REDO_FULL) && (value > node.n_alpha)) && ((redo == BOT_REDO_DEPTH) || (value < node.n_beta)))
			{
				// Better than expected: look again, properly this time.
				next.n_beta = (0 - node.n_alpha);
				next.n_depth = (node.n_depth - 1);
				if (((redo == BOT_REDO_DEPTH) && ((node.n_beta - node.n_alpha) > 1)))
				{
					next.n_alpha = (next.n_beta - 1);
					node.n_redo = BOT_REDO_WINDOW;
				}
				else
				{
					next.n_alpha = (0 - node.n_beta);
					node.n_redo = BOT_REDO_FULL;
				}
				node = next;
				state = BOT_STATE_ENTER;
			}
			else
			{
				ChessBotTakeBack(node);
				if ((node.n_ply == 0))
					value = ChessBotJudgeRootMove(node, value);
				if ((value > node.n_best))
				{
					node.n_best = value;
					node.n_best_move = node.n_move;
					if ((node.n_ply == 0))
						bot_root_best = (bot_root_index - 1);
				}
				if ((value > node.n_alpha))
				{
					if ((node.n_ply || !chess_noise))
						node.n_alpha = value;
					if ((value >= node.n_beta))
					{
						bot_move_top = node.n_stack;
						if ((node.n_depth > 0))
						{
							if (node.n_move_quiet)
								ChessBotRewardQuiet(node);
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
float CHESS_BOT_LEVELS = 7;

float() ChessBotConfiguredLevel =
{
	local float level;

	level = floor(cvar("chessbotlevel"));
	if ((level < 1))
		level = floor(cvar("botdepth"));
	if ((level < 1))
		level = 3;
	if ((level > CHESS_BOT_LEVELS))
		level = CHESS_BOT_LEVELS;
	return (level);
};

// Each level sets how many moves ahead to look, how many positions to look at in
// a turn, how far to follow captures and how careless to be. Weaker levels add
// up to chess_noise points, a pawn being 100, to every move they consider, and in
// some turns they overlook that a piece can be taken back.
void() ChessBotApplyLevel =
{
	local float level;
	local float configured;
	local float oversight;

	level = ChessBotConfiguredLevel();
	chess_noise = 0;
	chess_qdepth = 6;
	oversight = 0;
	if ((level == 1))
	{
		chess_bot_target_depth = 1;
		chess_bot_work_limit = 1000;
		chess_qdepth = 1;
		chess_noise = 120;
		oversight = 0.5;
	}
	else if ((level == 2))
	{
		chess_bot_target_depth = 1;
		chess_bot_work_limit = 1500;
		chess_noise = 60;
		oversight = 0.06;
	}
	else if ((level == 3))
	{
		chess_bot_target_depth = 2;
		chess_bot_work_limit = 3000;
		chess_noise = 60;
	}
	else if ((level == 4))
	{
		chess_bot_target_depth = 3;
		chess_bot_work_limit = 6000;
	}
	else if ((level == 5))
	{
		chess_bot_target_depth = 4;
		chess_bot_work_limit = 12000;
	}
	else if ((level == 6))
	{
		chess_bot_target_depth = 5;
		chess_bot_work_limit = 24000;
	}
	else
	{
		chess_bot_target_depth = 8;
		chess_bot_work_limit = 48000;
	}
	if ((random() < oversight))
		chess_qdepth = 0;
	configured = floor(cvar("botwork"));
	if ((configured > 0))
	{
		if ((configured < 100))
			configured = 100;
		if ((configured > 200000))
			configured = 200000;
		chess_bot_work_limit = configured;
	}
	configured = floor(cvar("botqdepth"));
	if ((configured >= 0))
	{
		if ((configured > 8))
			configured = 8;
		chess_qdepth = configured;
	}
};

void() ChessBotRememberInvariants =
{
	chess_bot_checksum_before = ChessPositionChecksum();
	chess_bot_player1_count_before = ChessLivePieceCount(player1);
	chess_bot_player2_count_before = ChessLivePieceCount(player2);
	chess_bot_player1_material_before = ChessMaterialTotal(player1);
	chess_bot_player2_material_before = ChessMaterialTotal(player2);
	chess_bot_en_passant_before = en_passant_flag;
	chess_bot_castle_flag_before = king_castle_move_flag;
	chess_bot_castle_rook_before = castle_to_move;
	chess_bot_pawning_before = pawning_enemy;
	chess_bot_occupancy_before = ChessOccupancyChecksum();
	chess_bot_player1_last_before = player1.last_moved;
	chess_bot_player2_last_before = player2.last_moved;
	chess_bot_player1_from_before = player1.last_move_from;
	chess_bot_player1_to_before = player1.last_move_to;
	chess_bot_player2_from_before = player2.last_move_from;
	chess_bot_player2_to_before = player2.last_move_to;
	chess_bot_selected_before = current_selected;
	chess_bot_dest_before = current_dest_int;
	chess_bot_ignore_before = ignore_canmove;
	chess_bot_castle_dest_before = castle_destination;
};

float() ChessBotInvariantsRestored =
{
	if ((ChessPositionChecksum() != chess_bot_checksum_before))
		return (FALSE);
	if ((ChessLivePieceCount(player1) != chess_bot_player1_count_before))
		return (FALSE);
	if ((ChessLivePieceCount(player2) != chess_bot_player2_count_before))
		return (FALSE);
	if ((ChessMaterialTotal(player1) != chess_bot_player1_material_before))
		return (FALSE);
	if ((ChessMaterialTotal(player2) != chess_bot_player2_material_before))
		return (FALSE);
	if ((en_passant_flag != chess_bot_en_passant_before))
		return (FALSE);
	if ((king_castle_move_flag != chess_bot_castle_flag_before))
		return (FALSE);
	if ((castle_to_move != chess_bot_castle_rook_before))
		return (FALSE);
	if ((pawning_enemy != chess_bot_pawning_before))
		return (FALSE);
	if ((ChessOccupancyChecksum() != chess_bot_occupancy_before))
		return (FALSE);
	if (!ChessOccupancyValid())
		return (FALSE);
	if ((player1.last_moved != chess_bot_player1_last_before))
		return (FALSE);
	if ((player2.last_moved != chess_bot_player2_last_before))
		return (FALSE);
	if ((player1.last_move_from != chess_bot_player1_from_before))
		return (FALSE);
	if ((player1.last_move_to != chess_bot_player1_to_before))
		return (FALSE);
	if ((player2.last_move_from != chess_bot_player2_from_before))
		return (FALSE);
	if ((player2.last_move_to != chess_bot_player2_to_before))
		return (FALSE);
	if ((current_selected != chess_bot_selected_before))
		return (FALSE);
	if ((current_dest_int != chess_bot_dest_before))
		return (FALSE);
	if ((ignore_canmove != chess_bot_ignore_before))
		return (FALSE);
	if ((castle_destination != chess_bot_castle_dest_before))
		return (FALSE);
	return (TRUE);
};

entity(entity side, entity after_piece) ChessBotNextRootPiece =
{
	local entity piece;

	piece = find(after_piece, chess_team, side.chess_team);
	while ((piece != world))
	{
		if ((ChessPieceLive(piece) && (piece.owner == side)))
			return (piece);
		piece = find(piece, chess_team, side.chess_team);
	}
	return (world);
};

// Lists the legal root moves at the bottom of the stack, where they stay. They
// start out shuffled within captures and quiet moves, since the first of several
// equally good moves is the one that gets played.
void() ChessBotListRootMoves =
{
	local entity node;
	local float move;
	local float other;
	local float i;
	local float count;

	node = bot_node_root;
	node.n_killer1 = 0;
	node.n_killer2 = 0;
	node.n_hash_move = 0;
	node.n_quiet_ok = TRUE;
	node.n_check = ChessBotAttacks(node.n_side.bot_king.at, node.n_side.opponent);
	bot_move_top = 300;
	node.n_stage = CHESS_STAGE_LIST_CAPTURES;
	node.n_ply = 1;	// ask for generated moves, not for the root list
	count = 0;
	move = ChessBotNextMove(node);
	while (move)
	{
		if (ChessBotMakeMove(node, move))
		{
			ChessBotTakeBack(node);
			count = (count + 1);
			i = count;
			if (node.n_move_quiet)
			{
				// Swap with a random earlier quiet move.
				i = (chess_root_captures + 1 + floor((random() * (count - chess_root_captures))));
				if ((i > count))
					i = count;
			}
			else
				chess_root_captures = count;
			if ((i != count))
			{
				other = bot_move_stack[i];
				bot_move_stack[count] = other;
			}
			bot_move_stack[i] = move;
		}
		move = ChessBotNextMove(node);
	}
	node.n_ply = 0;
	bot_root_count = count;
};

void() ChessBotStartIteration =
{
	bot_node_root.n_depth = chess_bot_iteration_depth;
	BotStartIteration();
};

void() ChessBotStartSearch =
{
	ChessRebuildOccupancy();
	chess_bot_side = current_turn;
	ChessBotSyncBoard(current_turn);
	bot_node_root.n_reversible = (chess_bot_repetition_count - 1);
	BotClearOrdering();
	ChessBotApplyLevel();
	chess_bot_iteration_depth = 1;
	chess_bot_completed_depth = 0;
	chess_bot_completed_piece = world;
	chess_bot_completed_dest = 0;
	chess_bot_completed_promotion = CHESS_PROMOTE_QUEEN;
	chess_bot_completed_score = (0 - BOT_INFINITY);
	chess_bot_nodes = 0;
	chess_bot_searching = TRUE;
	ChessBotRememberInvariants();
	chess_root_captures = 0;
	ChessBotListRootMoves();
	ChessBotStartIteration();
};

// Takes over the best move this iteration has found, which may still be under
// way: its first move is the previous best, so any later best is a real gain.
void() ChessBotAcceptBestMove =
{
	local entity from;
	local entity target;
	local float move;
	local float index;

	if (!bot_root_best)
		return;
	move = BotPromoteRootMove();
	chess_bot_completed_score = bot_node_root.n_best;
	chess_bot_completed_promotion = (floor((move / CHESS_MOVE_PROMOTION)) + 1);
	move = (move - ((chess_bot_completed_promotion - 1) * CHESS_MOVE_PROMOTION));
	index = floor((move / BOT_MOVE_TO));
	target = bot_square[index];
	from = bot_square[(move - (index * BOT_MOVE_TO))];
	chess_bot_completed_piece = chess_board[from.sq_loc];
	chess_bot_completed_dest = target.sq_loc;
};

void(string reason) ChessBotFailSafe =
{
	bprint("** CHESS COMPUTER ERROR: ");
	bprint(reason);
	bprint("; continuing as a human player\n");
	chess_bot_searching = FALSE;
	current_selected = world;
	current_dest_int = 0;
	ignore_canmove = world;
	en_passant_flag = FALSE;
	king_castle_move_flag = FALSE;
	castle_to_move = world;
	pawning_enemy = world;
	action_flag = FALSE;
	cvar_set("bot", "0");
	CheckersApplyBotCvars();
	ChessRebuildOccupancy();
	ClearSelectionEffect();
	ClearLastHighlight();
};

void() ChessBotPrintMove =
{
	bprint("\xC3\xE8\xE5\xF3\xF3: ");
	if ((ChessPieceType(chess_bot_completed_piece) == CHESS_PAWN)) bprint("Pawn ");
	else if ((ChessPieceType(chess_bot_completed_piece) == CHESS_KNIGHT)) bprint("Knight ");
	else if ((ChessPieceType(chess_bot_completed_piece) == CHESS_BISHOP)) bprint("Bishop ");
	else if ((ChessPieceType(chess_bot_completed_piece) == CHESS_ROOK)) bprint("Rook ");
	else if ((ChessPieceType(chess_bot_completed_piece) == CHESS_QUEEN)) bprint("Queen ");
	else if ((ChessPieceType(chess_bot_completed_piece) == CHESS_KING)) bprint("King ");
	bprint(ftos(chess_bot_completed_piece.location));
	if ((ChessCapturedForMove(chess_bot_completed_piece, chess_bot_completed_dest) != world))
		bprint(" x ");
	else
		bprint(" - ");
	bprint(ftos(chess_bot_completed_dest));
	bprint("\n");
	if (cvar("botdebug"))
	{
		bprint("** Chess computer depth ");
		bprint(ftos(chess_bot_completed_depth));
		bprint(", positions ");
		bprint(ftos(chess_bot_nodes));
		bprint(", score ");
		bprint(ftos(chess_bot_completed_score));
		bprint("\n");
	}
};

float(entity actor, entity piece, float to_loc, float promotion) ChessBotExecuteMove =
{
	local vector dest_org;
	local float from_loc;

	if ((((actor == world) || (piece == world)) || game_checkers))
		return (FALSE);
	ChessRebuildOccupancy();
	if (!ChessOccupancyValid())
		return (FALSE);
	if (!ChessMoveIsLegal(piece, to_loc, promotion))
		return (FALSE);
	from_loc = piece.location;
	current_selected = piece;
	current_dest_int = to_loc;
	current_destination = ftos(to_loc);
	if (!CanMove(current_selected, current_dest_int, TRUE))
		return (FALSE);
	chess_bot_pending_promotion = promotion;
	action_flag = TRUE;
	ClearSelectionEffect();
	ClearLastHighlight();
	dest_org = LocationToVector(current_dest_int);
	setorigin(dest_ent, dest_org);
	mystuffcmd(actor, "play effects/button.wav\n");
	if ((current_selected.think != FoundTarget))
		WalkToDest(actor);
	current_turn.last_moved = current_selected;
	current_turn.last_move_from = from_loc;
	current_turn.last_move_to = current_dest_int;
	LastMoved = current_selected;
	LastMovedLocation = current_dest_int;
	current_selected.location = current_dest_int;
	current_selected.hasmoved = TRUE;
	current_turn.chess_flags = (current_turn.chess_flags - (current_turn.chess_flags & CF_SELECTED_PIECE));
	return (TRUE);
};

void() ChessBotFinishNoMove =
{
	ChessFinishNoLegalMoves(current_turn, current_turn.opponent);
};

void() ChessBotFinishSearch =
{
	if (!ChessBotInvariantsRestored())
	{
		ChessBotFailSafe("search state was not restored");
		return;
	}
	if ((chess_bot_completed_piece == world))
	{
		ChessBotFinishNoMove();
		chess_bot_searching = FALSE;
		return;
	}
	ChessBotPrintMove();
	if (!ChessBotExecuteMove(current_turn, chess_bot_completed_piece, chess_bot_completed_dest, chess_bot_completed_promotion))
	{
		ChessBotFailSafe("live validation rejected selected move");
		return;
	}
	chess_bot_searching = FALSE;
};

void() ChessBotThink =
{
	local float finished;

	if (((game_checkers || gameover) || (current_turn == world)))
	{
		chess_bot_thinker = world;
		chess_bot_searching = FALSE;
		remove(self);
		return;
	}
	if (!current_turn.is_bot)
	{
		chess_bot_thinker = world;
		chess_bot_searching = FALSE;
		remove(self);
		return;
	}
	if (action_flag)
	{
		self.nextthink = (time + 0.05);
		return;
	}
	if (((current_turn.owner != world) && current_turn.owner.menu_screen))
	{
		self.nextthink = (time + 0.1);
		return;
	}
	if ((!bot_think_announced && (time >= bot_think_deadline)))
	{
		mysprint(current_turn, "Computer thinking\n");
		bot_think_announced = TRUE;
	}
	if (!chess_bot_searching)
	{
		ChessBotStartSearch();
		if (!ChessOccupancyValid())
		{
			ChessBotFailSafe("invalid board occupancy");
			chess_bot_thinker = world;
			remove(self);
			return;
		}
	}
	finished = ChessBotRunSearch((chess_bot_nodes + BotBatchSize()));
	if ((!finished && ((chess_bot_nodes < chess_bot_work_limit) || !chess_bot_completed_depth)))
	{
		self.nextthink = (time + 0.01);
		return;
	}
	ChessBotAcceptBestMove();
	if (finished)
	{
		chess_bot_completed_depth = chess_bot_iteration_depth;
		// Looking further cannot change an only move or improve on a mate.
		if ((((chess_bot_iteration_depth < chess_bot_target_depth) && (bot_root_count > 1)) && (fabs(chess_bot_completed_score) < (BOT_MATE - 1000))))
		{
			chess_bot_iteration_depth = (chess_bot_iteration_depth + 1);
			ChessBotStartIteration();
			self.nextthink = (time + 0.01);
			return;
		}
	}
	ChessBotFinishSearch();
	chess_bot_thinker = world;
	remove(self);
};

void() ChessCancelBotSearch =
{
	if ((chess_bot_thinker != world))
	{
		remove(chess_bot_thinker);
		chess_bot_thinker = world;
	}
	chess_bot_searching = FALSE;
	chess_bot_side = world;
};

void() ChessMaybeScheduleBotTurn =
{
	ChessCancelBotSearch();
	if (((game_checkers || gameover) || (current_turn == world)))
		return;
	if (!current_turn.is_bot)
		return;
	if (action_flag)
		return;
	chess_bot_thinker = spawn();
	setmodel(chess_bot_thinker, "progs/null.mdl");
	chess_bot_thinker.think = ChessBotThink;
	chess_bot_thinker.nextthink = (time + CheckersBotDelay());
	bot_think_deadline = (time + BOT_THINK_ANNOUNCE_DELAY);
	bot_think_announced = FALSE;
};

void() ChessBotPromotePawn =
{
	if ((chess_bot_pending_promotion == CHESS_PROMOTE_ROOK))
		QueenTo = "chess_rook";
	else if ((chess_bot_pending_promotion == CHESS_PROMOTE_BISHOP))
		QueenTo = "chess_bishop";
	else if ((chess_bot_pending_promotion == CHESS_PROMOTE_KNIGHT))
		QueenTo = "chess_knight";
	else
		QueenTo = "chess_queen";
	chess_bot_pending_promotion = CHESS_PROMOTE_QUEEN;
	MakeQueen();
};
