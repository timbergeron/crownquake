// Vanilla-compatible chess search and scheduling.

float CHESS_BOT_INVALID = -1234567;
float CHESS_BOT_MATE = 90000;
float CHESS_BOT_FALLBACK_WORK_LIMIT = 100000;
float chess_bot_white_pawns[9];
float chess_bot_black_pawns[9];
float chess_bot_white_pawn_min[9];
float chess_bot_black_pawn_max[9];
// Moves are stored packed (see ChessBotPackMove); 0 means none.
float chess_bot_killer1[8];
float chess_bot_killer2[8];
float chess_bot_history[768];
float chess_bot_pv[64];
float chess_bot_previous_pv[8];
float chess_bot_repetition_key1[64];
float chess_bot_repetition_key2[64];
float chess_bot_repetition_count;
float chess_bot_line_key1[8];
float chess_bot_line_key2[8];
float chess_bot_position_key1;
float chess_bot_position_key2;
// Sum of every piece's square key; the search updates it move by move.
float chess_bot_board_key1;
float chess_bot_board_key2;
// The same sum over pawns alone, which keys the pawn structure cache.
float chess_bot_pawn_key1;
float chess_bot_pawn_key2;

float() ChessBotQuiescenceDepth =
{
	local float depth;

	depth = floor(cvar("botqdepth"));
	if ((depth < 0))
		depth = 0;
	if ((depth > 4))
		depth = 4;
	return (depth);
};

// Gives a piece the pair of pseudo-random values that stand for its type,
// colour, square and moved flag. A position's key is the sum over its pieces, so
// a move only has to swap the keys of the pieces it touches. Each value stays
// below 2^18 so that 32 of them add up exactly in a float.
void(entity piece) ChessBotSetPieceKey =
{
	local float code;
	local float mixed;

	code = ChessPieceType(piece);
	piece.chess_type = code;
	if ((piece.piece_dir < 0))
		code = (code + 6);
	if (piece.hasmoved)
		code = (code + 13);
	code = ((code * 100) + piece.location);
	mixed = (code * code);
	mixed = (mixed - (floor((mixed / 4093)) * 4093));
	mixed = ((mixed * mixed) + (code * 7));
	piece.piece_key1 = (mixed - (floor((mixed / 262139)) * 262139));
	mixed = ((code * code) + 1000);
	mixed = (mixed - (floor((mixed / 4091)) * 4091));
	mixed = ((mixed * mixed) + (code * 13));
	piece.piece_key2 = (mixed - (floor((mixed / 262133)) * 262133));
};

void(entity side) ChessBotAddSideKeys =
{
	local entity piece;

	if ((side == world))
		return;
	piece = side.piece_first;
	while ((piece != world))
	{
		if ((piece.health > 0))
		{
			ChessBotSetPieceKey(piece);
			chess_bot_board_key1 = (chess_bot_board_key1 + piece.piece_key1);
			chess_bot_board_key2 = (chess_bot_board_key2 + piece.piece_key2);
			if ((piece.chess_type == CHESS_PAWN))
			{
				chess_bot_pawn_key1 = (chess_bot_pawn_key1 + piece.piece_key1);
				chess_bot_pawn_key2 = (chess_bot_pawn_key2 + piece.piece_key2);
			}
		}
		piece = piece.piece_next;
	}
};

// Prepares the piece lists and board key from the live entities. Anything that
// moves pieces outside the search has to call this before the next search step.
void() ChessBotSyncBoard =
{
	LinkLivePieces();
	chess_bot_board_key1 = 0;
	chess_bot_board_key2 = 0;
	chess_bot_pawn_key1 = 0;
	chess_bot_pawn_key2 = 0;
	ChessBotAddSideKeys(player1);
	ChessBotAddSideKeys(player2);
};

// Completes the board key with the side to move and any en passant square.
void(entity side) ChessBotBuildPositionKey =
{
	local entity mover;
	local float context;

	context = 0;
	if ((side != world))
	{
		if ((side.chess_team == "black"))
			context = 100;
		mover = side.opponent;
		if (((mover != world) && (mover.last_moved != world)))
		{
			// Only a pawn's double step changes the location code by exactly 2
			// and can be captured en passant.
			if ((fabs((mover.last_move_to - mover.last_move_from)) == 2))
			{
				if ((ChessPieceType(mover.last_moved) == CHESS_PAWN))
					context = (context + mover.last_move_to);
			}
		}
	}
	chess_bot_position_key1 = (chess_bot_board_key1 + (context * 1009));
	chess_bot_position_key2 = (chess_bot_board_key2 + (context * 2003));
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
	ChessBotSyncBoard();
	ChessBotBuildPositionKey(side);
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
	chess_bot_repetition_key1[chess_bot_repetition_count] = chess_bot_position_key1;
	chess_bot_repetition_key2[chess_bot_repetition_count] = chess_bot_position_key2;
	chess_bot_repetition_count = (chess_bot_repetition_count + 1);
};

float(entity side) ChessBotGamePositionOccurrences =
{
	local float i;
	local float count;

	ChessBotBuildPositionKey(side);
	count = 0;
	i = 0;
	while ((i < chess_bot_repetition_count))
	{
		if (((chess_bot_repetition_key1[i] == chess_bot_position_key1) && (chess_bot_repetition_key2[i] == chess_bot_position_key2)))
			count = (count + 1);
		i = (i + 1);
	}
	return (count);
};

float(entity side, float ply) ChessBotSearchPositionRepeated =
{
	local float i;
	local float count;
	local float row;

	ChessBotBuildPositionKey(side);
	count = 0;
	i = 0;
	while ((i < chess_bot_repetition_count))
	{
		if (((chess_bot_repetition_key1[i] == chess_bot_position_key1) && (chess_bot_repetition_key2[i] == chess_bot_position_key2)))
			count = (count + 1);
		i = (i + 1);
	}
	row = floor(ply);
	i = 1;
	while (((i < row) && (i < 8)))
	{
		if (((chess_bot_line_key1[i] == chess_bot_position_key1) && (chess_bot_line_key2[i] == chess_bot_position_key2)))
			count = (count + 1);
		i = (i + 1);
	}
	if (((row >= 1) && (row < 8)))
	{
		chess_bot_line_key1[row] = chess_bot_position_key1;
		chess_bot_line_key2[row] = chess_bot_position_key2;
	}
	return (count >= 2);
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
		if (((piece.health > 0) && (piece.chess_type == CHESS_PAWN)))
		{
			file_num = floor((piece.location / 10));
			rank_num = (piece.location - (file_num * 10));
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
	x = GetX(pawn.location);
	y = GetY(pawn.location);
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
		if (((piece.health > 0) && (piece.chess_type == CHESS_PAWN)))
			total = (total + ChessBotPawnStructureScore(piece));
		piece = piece.piece_next;
	}
	return (total);
};

// Pawns move in few of the positions a search visits, so their structure is
// kept in a small direct-mapped cache. An entry depends on nothing but the
// pawns named by its key and never goes stale; the zeroed initial entries are
// correct for a board without pawns.
float CHESS_PAWN_CACHE_SIZE = 61;
float chess_pawn_cache_key1[61];
float chess_pawn_cache_key2[61];
float chess_pawn_cache_white[61];
float chess_pawn_cache_black[61];
float chess_pawn_cache_white_files[61];
float chess_pawn_cache_black_files[61];
// The entry for the position being evaluated. In the file masks, bit x-1 is set
// when that side has a pawn on file x.
float chess_pawn_key1;
float chess_pawn_key2;
float chess_pawn_white;
float chess_pawn_black;
float chess_pawn_white_files;
float chess_pawn_black_files;

void(entity side) ChessBotLoadPawnStructure =
{
	local float slot;
	local float file_num;
	local float bit;

	if (((chess_pawn_key1 == chess_bot_pawn_key1) && (chess_pawn_key2 == chess_bot_pawn_key2)))
		return;
	chess_pawn_key1 = chess_bot_pawn_key1;
	chess_pawn_key2 = chess_bot_pawn_key2;
	slot = (chess_pawn_key1 - (floor((chess_pawn_key1 / CHESS_PAWN_CACHE_SIZE)) * CHESS_PAWN_CACHE_SIZE));
	if (((chess_pawn_cache_key1[slot] == chess_pawn_key1) && (chess_pawn_cache_key2[slot] == chess_pawn_key2)))
	{
		chess_pawn_white = chess_pawn_cache_white[slot];
		chess_pawn_black = chess_pawn_cache_black[slot];
		chess_pawn_white_files = chess_pawn_cache_white_files[slot];
		chess_pawn_black_files = chess_pawn_cache_black_files[slot];
		return;
	}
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
	if ((side.chess_team == "black"))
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

float(entity king, float x, float y) ChessBotKingSafetyScore =
{
	local entity occupant;
	local float file_num;
	local float last_file;
	local float score;

	score = 0;
	if ((king.hasmoved && ((x == 3) || (x == 7))))
		score = 25;
	y = (y + king.piece_dir);
	if (((y < 1) || (y > 8)))
		return (score);
	file_num = (x - 1);
	if ((file_num < 1))
		file_num = 1;
	last_file = (x + 1);
	if ((last_file > 8))
		last_file = 8;
	while ((file_num <= last_file))
	{
		occupant = chess_board[((file_num * 10) + y)];
		if ((occupant != world))
		{
			if (((occupant.owner == king.owner) && (occupant.chess_type == CHESS_PAWN)))
				score = (score + 6);
		}
		file_num = (file_num + 1);
	}
	return (score);
};

// Cheap mobility deliberately ignores pins and attacked king squares. Full
// legal generation here would dominate leaf evaluation cost; occupancy-based
// reach still identifies trapped and active pieces well enough for scoring.
//
// A ray stops at the first piece and counts it only if it is an enemy.
float(float x, float y, entity side) ChessBotStepMobility =
{
	local entity occupant;

	if (!((((x >= 1) && (x <= 8)) && (y >= 1)) && (y <= 8)))
		return (0);
	occupant = chess_board[((x * 10) + y)];
	if ((occupant == world))
		return (1);
	return ((occupant.owner != side));
};

float(float x, float y, float dx, float dy, entity side) ChessBotRayMobility =
{
	local entity occupant;
	local float count;

	count = 0;
	x = (x + dx);
	y = (y + dy);
	while (((((x >= 1) && (x <= 8)) && (y >= 1)) && (y <= 8)))
	{
		occupant = chess_board[((x * 10) + y)];
		if ((occupant != world))
		{
			if ((occupant.owner != side))
				count = (count + 1);
			return (count);
		}
		count = (count + 1);
		x = (x + dx);
		y = (y + dy);
	}
	return (count);
};

float(float loc, float direction) ChessBotPawnCanAdvance =
{
	return ((chess_board[(loc + direction)] == world));
};

// Assumes the square directly ahead is already known to be empty.
float(entity pawn, float y) ChessBotPawnCanDouble =
{
	if (pawn.hasmoved)
		return (FALSE);
	if ((pawn.piece_dir > 0))
	{
		if ((y != 2))
			return (FALSE);
	}
	else if ((y != 7))
		return (FALSE);
	return ((chess_board[(pawn.location + (pawn.piece_dir * 2))] == world));
};

// The caller has checked that to_loc is on the board; y is the pawn's rank.
float(entity pawn, float to_loc, float y) ChessBotPawnCanCapture =
{
	local entity target;

	target = chess_board[to_loc];
	if ((target != world))
	{
		if ((target.owner == pawn.owner))
			return (FALSE);
		return ((target.chess_type != CHESS_KING));
	}
	// En passant is only ever possible from the fifth rank.
	if ((pawn.piece_dir > 0))
	{
		if ((y != 5))
			return (FALSE);
	}
	else if ((y != 4))
		return (FALSE);
	return ((ChessEnPassantCaptured(pawn, to_loc) != world));
};

float(entity piece, float piece_type, float x, float y) ChessBotPseudoMobility =
{
	local entity side;
	local float mobility;
	local float direction;

	side = piece.owner;
	mobility = 0;

	if ((piece_type == CHESS_PAWN))
	{
		direction = piece.piece_dir;
		if (ChessBotPawnCanAdvance(piece.location, direction))
		{
			mobility = 1;
			if (ChessBotPawnCanDouble(piece, y))
				mobility = 2;
		}
		if ((x > 1))
			mobility = (mobility + ChessBotPawnCanCapture(piece, ((piece.location - 10) + direction), y));
		if ((x < 8))
			mobility = (mobility + ChessBotPawnCanCapture(piece, ((piece.location + 10) + direction), y));
		return (mobility);
	}
	if ((piece_type == CHESS_KNIGHT))
	{
		mobility = (mobility + ChessBotStepMobility((x + 2), (y + 1), side));
		mobility = (mobility + ChessBotStepMobility((x + 2), (y - 1), side));
		mobility = (mobility + ChessBotStepMobility((x - 2), (y + 1), side));
		mobility = (mobility + ChessBotStepMobility((x - 2), (y - 1), side));
		mobility = (mobility + ChessBotStepMobility((x + 1), (y + 2), side));
		mobility = (mobility + ChessBotStepMobility((x + 1), (y - 2), side));
		mobility = (mobility + ChessBotStepMobility((x - 1), (y + 2), side));
		mobility = (mobility + ChessBotStepMobility((x - 1), (y - 2), side));
		return (mobility);
	}
	if ((piece_type == CHESS_KING))
	{
		// Castling destinations are deliberately not counted as reach.
		mobility = (mobility + ChessBotStepMobility((x + 1), y, side));
		mobility = (mobility + ChessBotStepMobility((x - 1), y, side));
		mobility = (mobility + ChessBotStepMobility(x, (y + 1), side));
		mobility = (mobility + ChessBotStepMobility(x, (y - 1), side));
		mobility = (mobility + ChessBotStepMobility((x + 1), (y + 1), side));
		mobility = (mobility + ChessBotStepMobility((x + 1), (y - 1), side));
		mobility = (mobility + ChessBotStepMobility((x - 1), (y + 1), side));
		mobility = (mobility + ChessBotStepMobility((x - 1), (y - 1), side));
		return (mobility);
	}
	if (((piece_type == CHESS_ROOK) || (piece_type == CHESS_QUEEN)))
	{
		mobility = (mobility + ChessBotRayMobility(x, y, 1, 0, side));
		mobility = (mobility + ChessBotRayMobility(x, y, -1, 0, side));
		mobility = (mobility + ChessBotRayMobility(x, y, 0, 1, side));
		mobility = (mobility + ChessBotRayMobility(x, y, 0, -1, side));
	}
	if (((piece_type == CHESS_BISHOP) || (piece_type == CHESS_QUEEN)))
	{
		mobility = (mobility + ChessBotRayMobility(x, y, 1, 1, side));
		mobility = (mobility + ChessBotRayMobility(x, y, 1, -1, side));
		mobility = (mobility + ChessBotRayMobility(x, y, -1, 1, side));
		mobility = (mobility + ChessBotRayMobility(x, y, -1, -1, side));
	}
	return (mobility);
};

// Results of ChessBotSideScore beyond the score itself.
float chess_scan_material;	// everything but pawns and king
float chess_scan_king_center;	// how central the king stands, 0 to 6

// Scores one side except for its king's distance from the centre, whose sign
// depends on the material left on both sides.
float(entity side, float own_files, float enemy_files) ChessBotSideScore =
{
	local entity piece;
	local float piece_type;
	local float x;
	local float y;
	local float center;
	local float mobility;
	local float advance;
	local float bishops;
	local float material;
	local float score;

	score = 0;
	bishops = 0;
	material = 0;
	chess_scan_king_center = 0;
	piece = side.piece_first;
	while ((piece != world))
	{
		if ((piece.health > 0))
		{
			piece_type = piece.chess_type;
			x = floor((piece.location / 10));
			y = (piece.location - (x * 10));
			center = (7 - (fabs((4.5 - x)) + fabs((4.5 - y))));
			mobility = ChessBotPseudoMobility(piece, piece_type, x, y);
			// Ranks advanced from the second rank, seen from this side.
			advance = (y - 2);
			if ((piece.piece_dir < 0))
				advance = (7 - y);
			if ((piece_type == CHESS_PAWN))
			{
				score = (((score + 100) + (advance * 5)) + (mobility * 2));
				if (((x >= 3) && (x <= 6)))
					score = (score + 3);
			}
			else if ((piece_type == CHESS_KNIGHT))
			{
				material = (material + 320);
				score = ((score + (center * 6)) + (mobility * 3));
			}
			else if ((piece_type == CHESS_BISHOP))
			{
				material = (material + 330);
				bishops = (bishops + 1);
				score = ((score + (center * 3)) + (mobility * 3));
			}
			else if ((piece_type == CHESS_ROOK))
			{
				material = (material + 500);
				score = ((score + ChessBotRookFileScore(x, own_files, enemy_files)) + (mobility * 2));
				if ((advance == 5))
					score = (score + 12);
			}
			else if ((piece_type == CHESS_QUEEN))
			{
				material = (material + 900);
				score = ((score + center) + mobility);
			}
			else
			{
				chess_scan_king_center = center;
				score = (((score + 20000) + ChessBotKingSafetyScore(piece, x, y)) + mobility);
			}
		}
		piece = piece.piece_next;
	}
	if ((bishops >= 2))
		score = (score + 25);
	chess_scan_material = material;
	return ((score + material));
};

float(entity side) ChessBotEvaluate =
{
	local float score;
	local float king_center;
	local float material;

	if (((side == world) || (side.opponent == world)))
		return (0);
	ChessBotLoadPawnStructure(side);
	if ((side.chess_team == "black"))
	{
		score = ((chess_pawn_black - chess_pawn_white) + ChessBotSideScore(side, chess_pawn_black_files, chess_pawn_white_files));
		material = chess_scan_material;
		king_center = chess_scan_king_center;
		score = (score - ChessBotSideScore(side.opponent, chess_pawn_white_files, chess_pawn_black_files));
	}
	else
	{
		score = ((chess_pawn_white - chess_pawn_black) + ChessBotSideScore(side, chess_pawn_white_files, chess_pawn_black_files));
		material = chess_scan_material;
		king_center = chess_scan_king_center;
		score = (score - ChessBotSideScore(side.opponent, chess_pawn_black_files, chess_pawn_white_files));
	}
	// Kings belong in the centre once the heavy pieces are gone and away from
	// it before then.
	king_center = ((king_center - chess_scan_king_center) * 4);
	if (((material + chess_scan_material) <= 2600))
		return ((score + king_center));
	return ((score - king_center));
};

float() ChessBotConfiguredLevel =
{
	local float level;

	level = floor(cvar("chessbotlevel"));
	if ((level < 1))
		level = floor(cvar("botdepth"));
	if ((level < 1))
		level = 3;
	if ((level > 5))
		level = 5;
	return (level);
};

float() ChessBotTargetDepth =
{
	local float level;

	level = ChessBotConfiguredLevel();
	if ((level == 1))
		return (1);
	if ((level <= 3))
		return (2);
	return (3);
};

float() ChessBotWorkLimit =
{
	local float configured;
	local float level;

	configured = floor(cvar("botwork"));
	if ((configured > 0))
	{
		if ((configured < 100))
			configured = 100;
		if ((configured > 12000))
			configured = 12000;
		return (configured);
	}
	level = ChessBotConfiguredLevel();
	if ((level == 1)) return (1200);
	if ((level == 2)) return (3200);
	if ((level == 3)) return (6500);
	if ((level == 4)) return (9000);
	return (12000);
};

float() ChessBotBatchSize =
{
	local float batch;

	batch = floor(cvar("botbatch"));
	if ((batch <= 0))
		batch = 4;
	if ((batch < 1))
		batch = 1;
	if ((batch > 24))
		batch = 24;
	return (batch);
};

float(entity side, float depth, float alpha, float beta, float ply) ChessBotSearch;
float(entity side, float alpha, float beta, float ply, float qdepth) ChessBotQuiescence;

float(float loc) ChessBotSquareIndex =
{
	return ((((GetX(loc) - 1) * 8) + (GetY(loc) - 1)));
};

float(entity side, entity piece, float to_loc) ChessBotHistoryIndex =
{
	local float side_offset;
	local float piece_offset;
	local float piece_type;
	local float file_num;
	local float rank_num;

	// Move ordering probes raw candidate destinations that can fall off the
	// board (e.g. a knight on b1 or an a-file pawn capture); those are never
	// legal, so report -1 instead of indexing chess_bot_history out of bounds.
	piece_type = ChessPieceType(piece);
	file_num = GetX(to_loc);
	rank_num = GetY(to_loc);
	if ((((((piece_type < CHESS_PAWN) || (piece_type > CHESS_KING)) || (file_num < 1)) || (file_num > 8)) || (rank_num < 1)) || (rank_num > 8))
		return (-1);
	side_offset = 0;
	if ((side.chess_team == "black"))
		side_offset = 384;
	piece_offset = ((piece_type - 1) * 64);
	return ((side_offset + piece_offset) + ChessBotSquareIndex(to_loc));
};

float(entity side, entity piece, float to_loc) ChessBotHistoryScore =
{
	local float history_index;

	history_index = ChessBotHistoryIndex(side, piece, to_loc);
	if ((history_index < 0))
		return (0);
	return (chess_bot_history[history_index]);
};

// One float holds a whole move: promotion, origin and destination. The move
// lists add the ordering class above that, in units of CHESS_MOVE_CLASS.
float CHESS_MOVE_PROMOTION = 16384;
float CHESS_MOVE_CLASS = 131072;

float(float from_loc, float to_loc, float promotion) ChessBotPackMove =
{
	return (((promotion * CHESS_MOVE_PROMOTION) + (from_loc * 128)) + to_loc);
};

void() ChessBotResetOrdering =
{
	local float i;

	i = 0;
	while ((i < 8))
	{
		chess_bot_killer1[i] = 0;
		chess_bot_killer2[i] = 0;
		chess_bot_previous_pv[i] = 0;
		chess_bot_line_key1[i] = 0;
		chess_bot_line_key2[i] = 0;
		i = (i + 1);
	}
	// Keep history across turns, but decay it so recent cutoffs dominate.
	i = 0;
	while ((i < 768))
	{
		chess_bot_history[i] = floor((chess_bot_history[i] * 0.5));
		i = (i + 1);
	}
};

void(float ply) ChessBotClearPVRow =
{
	local float row;
	local float i;

	row = floor(ply);
	if (((row < 0) || (row > 7)))
		return;
	i = row;
	while ((i < 8))
	{
		chess_bot_pv[((row * 8) + i)] = 0;
		i = (i + 1);
	}
};

void(float ply, float from_loc, float to_loc, float promotion) ChessBotSetPV =
{
	local float row;
	local float i;

	row = floor(ply);
	if (((row < 0) || (row > 7)))
		return;
	chess_bot_pv[((row * 8) + row)] = ChessBotPackMove(from_loc, to_loc, promotion);
	i = (row + 1);
	while ((i < 8))
	{
		chess_bot_pv[((row * 8) + i)] = chess_bot_pv[(((row + 1) * 8) + i)];
		i = (i + 1);
	}
};

void() ChessBotCommitPV =
{
	local float i;

	i = 0;
	while ((i < 8))
	{
		chess_bot_previous_pv[i] = chess_bot_pv[i];
		i = (i + 1);
	}
};

void(entity side, entity piece, float to_loc, float promotion, float ply, float depth) ChessBotRecordQuietCutoff =
{
	local float row;
	local float move;
	local float history_index;
	local float bonus;

	row = floor(ply);
	if (((row >= 0) && (row <= 7)))
	{
		move = ChessBotPackMove(piece.location, to_loc, promotion);
		if ((chess_bot_killer1[row] != move))
		{
			chess_bot_killer2[row] = chess_bot_killer1[row];
			chess_bot_killer1[row] = move;
		}
	}
	history_index = ChessBotHistoryIndex(side, piece, to_loc);
	if ((history_index < 0))
		return;
	bonus = ((depth * depth) * 4);
	if ((bonus < 1))
		bonus = 1;
	chess_bot_history[history_index] = (chess_bot_history[history_index] + bonus);
	if ((chess_bot_history[history_index] > 10000))
		chess_bot_history[history_index] = 10000;
};

// Lower values are searched first. Promotions and favorable captures usually
// produce the strongest alpha-beta cutoffs; losing captures follow them. When
// the king is in check, quiet evasions form the final class.
float(entity piece, entity captured, float to_loc, float in_check) ChessBotMoveOrderClass =
{
	local float exchange_score;

	if (ChessWouldPromote(piece, to_loc))
		return (1);
	if ((captured != world))
	{
		exchange_score = ((ChessMaterialValue(captured) * 10) - ChessMaterialValue(piece));
		if ((exchange_score >= 7000))
			return (1);
		if ((exchange_score >= 3500))
			return (2);
		if ((exchange_score >= 1500))
			return (3);
		return (4);
	}
	if (in_check)
		return (5);
	return (0);
};

// ---------------------------------------------------------------------------
// Move lists. Each node pushes its pseudo-legal moves onto one shared stack with
// their ordering class already decided, then takes them class by class. Deciding
// the class once matters for more than speed: history scores rise while a node
// is being searched, and a move whose class changed between passes could
// otherwise be passed over.
// ---------------------------------------------------------------------------
float CHESS_MOVE_STACK_MAX = 1024;
float chess_move_stack[1024];
float chess_move_top;

// Settings of the list being generated.
entity chess_gen_side;
float chess_gen_captures_only;	// quiescence: leave quiet moves out
float chess_gen_evasions;	// quiescence in check: every quiet move is class 5
float chess_gen_pv;
float chess_gen_killer1;
float chess_gen_killer2;

void(entity piece, entity captured, float to_loc) ChessBotPushMove =
{
	local float move;
	local float tactical_class;
	local float order_class;
	local float promotion;
	local float max_promotion;

	max_promotion = CHESS_PROMOTE_QUEEN;
	if (ChessWouldPromote(piece, to_loc))
	{
		max_promotion = CHESS_PROMOTE_KNIGHT;
		tactical_class = 1;
	}
	else if ((captured != world))
		tactical_class = ChessBotMoveOrderClass(piece, captured, to_loc, FALSE);
	else
	{
		tactical_class = 0;
		if (chess_gen_captures_only)
			return;
	}
	promotion = CHESS_PROMOTE_QUEEN;
	while ((promotion <= max_promotion))
	{
		move = ChessBotPackMove(piece.location, to_loc, promotion);
		if (chess_gen_evasions)
		{
			order_class = tactical_class;
			if (!order_class)
				order_class = 5;
		}
		else if (chess_gen_captures_only)
			order_class = tactical_class;
		else if ((move == chess_gen_pv))
			order_class = 1;
		else if (tactical_class)
			order_class = (tactical_class + 1);
		else if (((move == chess_gen_killer1) || (move == chess_gen_killer2)))
			order_class = 6;
		else if ((ChessBotHistoryScore(chess_gen_side, piece, to_loc) > 0))
			order_class = 7;
		else
			order_class = 8;
		if ((chess_move_top >= CHESS_MOVE_STACK_MAX))
		{
			chess_bot_abort = TRUE;
			return;
		}
		chess_move_stack[chess_move_top] = ((order_class * CHESS_MOVE_CLASS) + move);
		chess_move_top = (chess_move_top + 1);
		promotion = (promotion + 1);
	}
};

// Considers one square for a piece; returns TRUE if a sliding piece can go on.
float(entity piece, float x, float y) ChessBotTryMove =
{
	local entity target;
	local float to_loc;

	if ((((x < 1) || (x > 8)) || ((y < 1) || (y > 8))))
		return (FALSE);
	to_loc = ((x * 10) + y);
	target = chess_board[to_loc];
	if ((target == world))
	{
		if (!chess_gen_captures_only)
			ChessBotPushMove(piece, world, to_loc);
		return (TRUE);
	}
	if ((target.owner != chess_gen_side))
	{
		if ((target.chess_type != CHESS_KING))
			ChessBotPushMove(piece, target, to_loc);
	}
	return (FALSE);
};

void(entity piece, float x, float y, float dx, float dy) ChessBotPushRay =
{
	x = (x + dx);
	y = (y + dy);
	while (ChessBotTryMove(piece, x, y))
	{
		x = (x + dx);
		y = (y + dy);
	}
};

// Squares are visited in ChessCandidateLocation order.
void(entity piece) ChessBotPushPieceMoves =
{
	local float piece_type;
	local float loc;
	local float x;
	local float y;
	local float direction;

	piece_type = piece.chess_type;
	loc = piece.location;
	x = floor((loc / 10));
	y = (loc - (x * 10));
	if ((piece_type == CHESS_PAWN))
	{
		direction = piece.piece_dir;
		if (ChessBotPawnCanAdvance(loc, direction))
		{
			ChessBotPushMove(piece, world, (loc + direction));
			if (ChessBotPawnCanDouble(piece, y))
				ChessBotPushMove(piece, world, (loc + (direction * 2)));
		}
		if ((x > 1))
		{
			if (ChessBotPawnCanCapture(piece, ((loc - 10) + direction), y))
				ChessBotPushMove(piece, ChessCapturedForMove(piece, ((loc - 10) + direction)), ((loc - 10) + direction));
		}
		if ((x < 8))
		{
			if (ChessBotPawnCanCapture(piece, ((loc + 10) + direction), y))
				ChessBotPushMove(piece, ChessCapturedForMove(piece, ((loc + 10) + direction)), ((loc + 10) + direction));
		}
		return;
	}
	if ((piece_type == CHESS_KNIGHT))
	{
		ChessBotTryMove(piece, (x + 2), (y + 1));
		ChessBotTryMove(piece, (x + 2), (y - 1));
		ChessBotTryMove(piece, (x - 2), (y + 1));
		ChessBotTryMove(piece, (x - 2), (y - 1));
		ChessBotTryMove(piece, (x + 1), (y + 2));
		ChessBotTryMove(piece, (x + 1), (y - 2));
		ChessBotTryMove(piece, (x - 1), (y + 2));
		ChessBotTryMove(piece, (x - 1), (y - 2));
		return;
	}
	if ((piece_type == CHESS_KING))
	{
		ChessBotTryMove(piece, (x + 1), y);
		ChessBotTryMove(piece, (x - 1), y);
		ChessBotTryMove(piece, x, (y + 1));
		ChessBotTryMove(piece, x, (y - 1));
		ChessBotTryMove(piece, (x + 1), (y + 1));
		ChessBotTryMove(piece, (x + 1), (y - 1));
		ChessBotTryMove(piece, (x - 1), (y + 1));
		ChessBotTryMove(piece, (x - 1), (y - 1));
		if (((!piece.hasmoved && (x == 5)) && !chess_gen_captures_only))
		{
			if (ChessPseudoLegalMove(piece, (loc - 20)))
				ChessBotPushMove(piece, world, (loc - 20));
			if (ChessPseudoLegalMove(piece, (loc + 20)))
				ChessBotPushMove(piece, world, (loc + 20));
		}
		return;
	}
	if ((piece_type != CHESS_BISHOP))
	{
		ChessBotPushRay(piece, x, y, 1, 0);
		ChessBotPushRay(piece, x, y, -1, 0);
		ChessBotPushRay(piece, x, y, 0, 1);
		ChessBotPushRay(piece, x, y, 0, -1);
	}
	if ((piece_type != CHESS_ROOK))
	{
		ChessBotPushRay(piece, x, y, 1, 1);
		ChessBotPushRay(piece, x, y, 1, -1);
		ChessBotPushRay(piece, x, y, -1, 1);
		ChessBotPushRay(piece, x, y, -1, -1);
	}
};

void(entity side) ChessBotPushSideMoves =
{
	local entity piece;

	chess_gen_side = side;
	piece = side.piece_first;
	while ((piece != world))
	{
		if ((piece.health > 0))
			ChessBotPushPieceMoves(piece);
		piece = piece.piece_next;
	}
};

// The root asks for ply -1: it has no killers and leads with the completed move.
void(entity side, float ply) ChessBotPushSearchMoves =
{
	local float row;

	chess_gen_captures_only = FALSE;
	chess_gen_evasions = FALSE;
	chess_gen_pv = 0;
	chess_gen_killer1 = 0;
	chess_gen_killer2 = 0;
	row = floor(ply);
	if ((row < 0))
	{
		if ((chess_bot_completed_piece != world))
			chess_gen_pv = ChessBotPackMove(chess_bot_completed_piece.location, chess_bot_completed_dest, chess_bot_completed_promotion);
	}
	else if ((row <= 7))
	{
		chess_gen_pv = chess_bot_previous_pv[row];
		chess_gen_killer1 = chess_bot_killer1[row];
		chess_gen_killer2 = chess_bot_killer2[row];
	}
	ChessBotPushSideMoves(side);
};

void(entity side, float in_check) ChessBotPushQuiescenceMoves =
{
	chess_gen_captures_only = !in_check;
	chess_gen_evasions = in_check;
	ChessBotPushSideMoves(side);
};

float chess_next_from;
float chess_next_to;
float chess_next_promotion;
float chess_next_index;
float chess_next_class;
float chess_next_higher;

// Splits a packed move, without its ordering class, into chess_next_*.
void(float move) ChessBotUnpackMove =
{
	chess_next_promotion = floor((move / CHESS_MOVE_PROMOTION));
	move = (move - (chess_next_promotion * CHESS_MOVE_PROMOTION));
	chess_next_from = floor((move / 128));
	chess_next_to = (move - (chess_next_from * 128));
};

// Finds the next move of a list in class order, scanning on from chess_next_index.
// Returns FALSE once every class is used up. chess_next_higher remembers the
// lowest entry seen above the current class, which says where to go next.
float(float base, float end) ChessBotNextMove =
{
	local float move;

	while (TRUE)
	{
		while ((chess_next_index < end))
		{
			move = chess_move_stack[chess_next_index];
			chess_next_index = (chess_next_index + 1);
			if ((move >= (chess_next_class + CHESS_MOVE_CLASS)))
			{
				if (((move < chess_next_higher) || !chess_next_higher))
					chess_next_higher = move;
			}
			else if ((move >= chess_next_class))
			{
				ChessBotUnpackMove((move - chess_next_class));
				return (TRUE);
			}
		}
		if (!chess_next_higher)
			return (FALSE);
		chess_next_class = (floor((chess_next_higher / CHESS_MOVE_CLASS)) * CHESS_MOVE_CLASS);
		chess_next_higher = 0;
		chess_next_index = base;
	}
	return (FALSE);
};

// Tuned so that one searched move costs what it did when the budget counted
// individual board probes; botwork and the level defaults keep their meaning.
float CHESS_WORK_PER_MOVE = 47;
// Whether the side about to move is in check. Set before every ChessBotScoreMove.
float chess_bot_mover_in_check;

// Makes a pseudo-legal move, scores it if it turns out legal, and takes it back.
float(entity side, entity piece, float to_loc, float promotion, float depth, float alpha, float beta, float ply) ChessBotScoreMove =
{
	local entity captured;
	local entity rook;
	local entity king;
	local entity old_last_moved;
	local float old_last_from;
	local float old_last_to;
	local float old_loc;
	local float old_hasmoved;
	local string old_classname;
	local float old_board_key1;
	local float old_board_key2;
	local float old_piece_key1;
	local float old_piece_key2;
	local float old_pawn_key1;
	local float old_pawn_key2;
	local float old_type;
	local float captured_loc;
	local float captured_health;
	local float rook_loc;
	local float rook_dest;
	local float score;
	local float legal;
	local float full_test;
	local float repetition_occurrences;

	score = CHESS_BOT_INVALID;
	chess_bot_work = (chess_bot_work + 1);
	if ((chess_bot_work > chess_bot_work_limit))
	{
		chess_bot_abort = TRUE;
		return (CHESS_BOT_INVALID);
	}
	old_loc = piece.location;
	king = get_king(side);
	full_test = chess_bot_mover_in_check;
	rook = world;
	if ((piece == king))
	{
		full_test = TRUE;
		// Castling is the only king move of two files.
		if ((fabs((to_loc - old_loc)) == 20))
		{
			if (chess_bot_mover_in_check)
				return (CHESS_BOT_INVALID);
			if (!ChessCastleTransitSafe(piece, to_loc))
				return (CHESS_BOT_INVALID);
			rook = ChessCastleRook(piece, to_loc);
			rook_dest = ChessCastleRookDest(piece, to_loc);
		}
	}
	captured = chess_board[to_loc];
	if ((captured == world))
	{
		if ((piece.chess_type == CHESS_PAWN))
		{
			captured = ChessEnPassantCaptured(piece, to_loc);
			if ((captured != world))
				full_test = TRUE;
		}
	}
	old_hasmoved = piece.hasmoved;
	old_classname = piece.classname;
	old_last_moved = side.last_moved;
	old_last_from = side.last_move_from;
	old_last_to = side.last_move_to;
	if ((captured != world))
	{
		captured_loc = captured.location;
		captured_health = captured.health;
		chess_board[captured_loc] = world;
		captured.location = 0;
		captured.health = -10;
	}
	chess_board[old_loc] = world;
	piece.location = to_loc;
	piece.hasmoved = TRUE;
	chess_board[to_loc] = piece;
	if ((rook != world))
	{
		rook_loc = rook.location;
		chess_board[rook_loc] = world;
		rook.location = rook_dest;
		rook.hasmoved = TRUE;
		chess_board[rook_dest] = rook;
	}
	if ((king == world))
		legal = FALSE;
	else if (full_test)
		legal = !ChessSquareAttacked(king.location, side.opponent);
	else
		legal = !ChessKingExposed(king.location, old_loc, side.opponent);
	if (legal)
	{
		if (ChessWouldPromote(piece, to_loc))
			ChessSetPromotionClass(piece, promotion);
		old_board_key1 = chess_bot_board_key1;
		old_board_key2 = chess_bot_board_key2;
		old_piece_key1 = piece.piece_key1;
		old_piece_key2 = piece.piece_key2;
		old_pawn_key1 = chess_bot_pawn_key1;
		old_pawn_key2 = chess_bot_pawn_key2;
		old_type = piece.chess_type;
		ChessBotSetPieceKey(piece);
		if ((old_type == CHESS_PAWN))
		{
			chess_bot_pawn_key1 = (chess_bot_pawn_key1 - old_piece_key1);
			chess_bot_pawn_key2 = (chess_bot_pawn_key2 - old_piece_key2);
			if ((piece.chess_type == CHESS_PAWN))
			{
				chess_bot_pawn_key1 = (chess_bot_pawn_key1 + piece.piece_key1);
				chess_bot_pawn_key2 = (chess_bot_pawn_key2 + piece.piece_key2);
			}
		}
		chess_bot_board_key1 = ((chess_bot_board_key1 - old_piece_key1) + piece.piece_key1);
		chess_bot_board_key2 = ((chess_bot_board_key2 - old_piece_key2) + piece.piece_key2);
		if ((captured != world))
		{
			chess_bot_board_key1 = (chess_bot_board_key1 - captured.piece_key1);
			chess_bot_board_key2 = (chess_bot_board_key2 - captured.piece_key2);
			if ((captured.chess_type == CHESS_PAWN))
			{
				chess_bot_pawn_key1 = (chess_bot_pawn_key1 - captured.piece_key1);
				chess_bot_pawn_key2 = (chess_bot_pawn_key2 - captured.piece_key2);
			}
		}
		if ((rook != world))
		{
			chess_bot_board_key1 = (chess_bot_board_key1 - rook.piece_key1);
			chess_bot_board_key2 = (chess_bot_board_key2 - rook.piece_key2);
			ChessBotSetPieceKey(rook);
			chess_bot_board_key1 = (chess_bot_board_key1 + rook.piece_key1);
			chess_bot_board_key2 = (chess_bot_board_key2 + rook.piece_key2);
		}
		side.last_moved = piece;
		side.last_move_from = old_loc;
		side.last_move_to = to_loc;
		repetition_occurrences = 0;
		if ((ply == 0))
			repetition_occurrences = ChessBotGamePositionOccurrences(side.opponent);
		chess_bot_nodes = (chess_bot_nodes + 1);
		chess_bot_work = (chess_bot_work + (CHESS_WORK_PER_MOVE - 1));
		if ((chess_bot_work > chess_bot_work_limit))
			chess_bot_abort = TRUE;
		if (!chess_bot_abort)
		{
			if ((depth > 0))
				score = -ChessBotSearch(side.opponent, (depth - 1), -beta, -alpha, (ply + 1));
			else
				score = -ChessBotQuiescence(side.opponent, -beta, -alpha, (ply + 1), ((0 - depth) - 1));
			if (((repetition_occurrences > 0) && (fabs(score) < (CHESS_BOT_MATE - 1000))))
				score = (score - (repetition_occurrences * 30));
		}
		side.last_moved = old_last_moved;
		side.last_move_from = old_last_from;
		side.last_move_to = old_last_to;
		piece.classname = old_classname;
		piece.piece_key1 = old_piece_key1;
		piece.piece_key2 = old_piece_key2;
		chess_bot_board_key1 = old_board_key1;
		chess_bot_board_key2 = old_board_key2;
		chess_bot_pawn_key1 = old_pawn_key1;
		chess_bot_pawn_key2 = old_pawn_key2;
		piece.chess_type = old_type;
	}
	chess_board[to_loc] = world;
	piece.location = old_loc;
	piece.hasmoved = old_hasmoved;
	chess_board[old_loc] = piece;
	if ((rook != world))
	{
		chess_board[rook_dest] = world;
		rook.location = rook_loc;
		rook.hasmoved = FALSE;	// or castling would not have been possible
		chess_board[rook_loc] = rook;
		if (legal)
			ChessBotSetPieceKey(rook);
	}
	if ((captured != world))
	{
		captured.location = captured_loc;
		captured.health = captured_health;
		chess_board[captured_loc] = captured;
	}
	if (chess_bot_abort)
		return (CHESS_BOT_INVALID);
	return (score);
};

// Continue unstable leaf positions through captures, promotions, and all
// legal check evasions. This prevents the fixed-depth search from stopping in
// the middle of an exchange and valuing a temporarily won piece as permanent.
float(entity side, float alpha, float beta, float ply, float qdepth) ChessBotQuiescence =
{
	local float in_check;
	local float score;
	local float best;
	local float any_move;
	local float base;
	local float end;
	local float next_index;
	local float next_class;
	local float next_higher;

	if (chess_bot_abort)
		return (0);
	if (ChessBotSearchPositionRepeated(side, ply))
		return (0);
	in_check = ChessInCheck(side);
	best = -100000;
	if (!in_check)
	{
		best = ChessBotEvaluate(side);
		if ((best >= beta))
			return (best);
		if ((best > alpha))
			alpha = best;
	}
	if ((qdepth <= 0))
	{
		if (in_check)
			return (ChessBotEvaluate(side));
		return (best);
	}
	any_move = FALSE;
	base = chess_move_top;
	ChessBotPushQuiescenceMoves(side, in_check);
	end = chess_move_top;
	next_index = base;
	next_class = CHESS_MOVE_CLASS;
	next_higher = 0;
	while (!chess_bot_abort)
	{
		chess_next_index = next_index;
		chess_next_class = next_class;
		chess_next_higher = next_higher;
		if (!ChessBotNextMove(base, end))
		{
			chess_move_top = base;
			if ((in_check && !any_move))
				return ((-CHESS_BOT_MATE) + ply);
			return (best);
		}
		next_index = chess_next_index;
		next_class = chess_next_class;
		next_higher = chess_next_higher;
		chess_bot_mover_in_check = in_check;
		score = ChessBotScoreMove(side, chess_board[chess_next_from], chess_next_to, chess_next_promotion, (0 - qdepth), alpha, beta, ply);
		if ((score != CHESS_BOT_INVALID))
		{
			any_move = TRUE;
			if ((score > best))
				best = score;
			if ((score > alpha))
				alpha = score;
			if ((alpha >= beta))
			{
				chess_move_top = base;
				return (best);
			}
		}
	}
	chess_move_top = base;
	return (0);
};

float(entity side, float depth, float alpha, float beta, float ply) ChessBotSearch =
{
	local entity piece;
	local float from_loc;
	local float to_loc;
	local float promotion;
	local float in_check;
	local float score;
	local float best;
	local float any_move;
	local float base;
	local float end;
	local float next_index;
	local float next_class;
	local float next_higher;

	if (chess_bot_abort)
		return (0);
	if ((depth <= 0))
	{
		ChessBotClearPVRow(ply);
		return (ChessBotQuiescence(side, alpha, beta, ply, ChessBotQuiescenceDepth()));
	}
	if (ChessBotSearchPositionRepeated(side, ply))
		return (0);
	ChessBotClearPVRow(ply);
	in_check = ChessInCheck(side);
	best = -100000;
	any_move = FALSE;
	base = chess_move_top;
	ChessBotPushSearchMoves(side, ply);
	end = chess_move_top;
	next_index = base;
	next_class = CHESS_MOVE_CLASS;
	next_higher = 0;
	while (!chess_bot_abort)
	{
		chess_next_index = next_index;
		chess_next_class = next_class;
		chess_next_higher = next_higher;
		if (!ChessBotNextMove(base, end))
		{
			chess_move_top = base;
			if (any_move)
				return (best);
			if (in_check)
				return ((-CHESS_BOT_MATE) + ply);
			return (0);
		}
		next_index = chess_next_index;
		next_class = chess_next_class;
		next_higher = chess_next_higher;
		from_loc = chess_next_from;
		to_loc = chess_next_to;
		promotion = chess_next_promotion;
		piece = chess_board[from_loc];
		chess_bot_mover_in_check = in_check;
		score = ChessBotScoreMove(side, piece, to_loc, promotion, depth, alpha, beta, ply);
		if ((score != CHESS_BOT_INVALID))
		{
			any_move = TRUE;
			if ((score > best))
			{
				best = score;
				ChessBotSetPV(ply, from_loc, to_loc, promotion);
			}
			if ((score > alpha))
				alpha = score;
			if ((alpha >= beta))
			{
				chess_move_top = base;
				if (((ChessCapturedForMove(piece, to_loc) == world) && !ChessWouldPromote(piece, to_loc)))
					ChessBotRecordQuietCutoff(side, piece, to_loc, promotion, ply, depth);
				return (best);
			}
		}
	}
	chess_move_top = base;
	return (0);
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

// Lists the root moves at the bottom of the move stack, where they stay while
// the iteration is spread over several frames. The best move of the previous
// iteration goes first.
void() ChessBotResetIteration =
{
	chess_move_top = 0;
	ChessBotPushSearchMoves(chess_bot_side, -1);
	chess_bot_root_end = chess_move_top;
	chess_bot_root_index = 0;
	chess_bot_root_class = CHESS_MOVE_CLASS;
	chess_bot_root_higher = 0;
	chess_bot_root_in_check = ChessInCheck(chess_bot_side);
	chess_bot_root_legal = 0;
	chess_bot_root_alpha = -100000;
	chess_bot_best_piece = world;
	chess_bot_best_dest = 0;
	chess_bot_best_promotion = CHESS_PROMOTE_QUEEN;
	chess_bot_best_score = -100000;
};

void() ChessBotStartSearch =
{
	ChessRebuildOccupancy();
	ChessBotSyncBoard();
	ChessBotResetOrdering();
	ChessBotClearPVRow(0);
	chess_bot_side = current_turn;
	chess_bot_target_depth = ChessBotTargetDepth();
	chess_bot_iteration_depth = 1;
	chess_bot_completed_depth = 0;
	chess_bot_completed_piece = world;
	chess_bot_completed_dest = 0;
	chess_bot_completed_promotion = CHESS_PROMOTE_QUEEN;
	chess_bot_completed_score = -100000;
	chess_bot_nodes = 0;
	chess_bot_work_limit = ChessBotWorkLimit();
	chess_bot_abort = FALSE;
	chess_bot_searching = TRUE;
	ChessBotRememberInvariants();
	ChessBotResetIteration();
};

void(string reason) ChessBotFailSafe =
{
	bprint("** CHESS COMPUTER ERROR: ");
	bprint(reason);
	bprint("; continuing as a human player\n");
	chess_bot_searching = FALSE;
	chess_bot_abort = FALSE;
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

// Considers a legal root move for the best one so far. The noise picks between
// equal moves, and makes level 1 careless.
void(entity piece, float to_loc, float promotion, float score) ChessBotOfferRootMove =
{
	chess_bot_root_legal = (chess_bot_root_legal + 1);
	if ((ChessBotConfiguredLevel() == 1))
		score = (score + (random() * 80));
	else
		score = (score + (random() * 0.01));
	if (((chess_bot_best_piece == world) || (score > chess_bot_best_score)))
	{
		chess_bot_best_piece = piece;
		chess_bot_best_dest = to_loc;
		chess_bot_best_promotion = promotion;
		chess_bot_best_score = score;
		ChessBotSetPV(0, piece.location, to_loc, promotion);
	}
};

// Searches the next root move. Returns TRUE to be called again, 0 when the
// iteration is complete and -1 when the move ran out of work budget.
float() ChessBotProcessRootMove =
{
	local entity piece;
	local float to_loc;
	local float promotion;
	local float score;

	chess_next_index = chess_bot_root_index;
	chess_next_class = chess_bot_root_class;
	chess_next_higher = chess_bot_root_higher;
	if (!ChessBotNextMove(0, chess_bot_root_end))
		return (0);
	chess_bot_root_index = chess_next_index;
	chess_bot_root_class = chess_next_class;
	chess_bot_root_higher = chess_next_higher;
	piece = chess_board[chess_next_from];
	to_loc = chess_next_to;
	promotion = chess_next_promotion;
	chess_bot_work = 0;
	chess_bot_abort = FALSE;
	chess_move_top = chess_bot_root_end;
	chess_bot_mover_in_check = chess_bot_root_in_check;
	// Cutoffs only bound a score from above, so a worse move can come back equal
	// to alpha. Searching from one below it makes a tie with the best move real.
	score = ChessBotScoreMove(chess_bot_side, piece, to_loc, promotion, chess_bot_iteration_depth, (chess_bot_root_alpha - 1), 100000, 0);
	if (chess_bot_abort)
		return (-1);
	if ((score != CHESS_BOT_INVALID))
	{
		if ((score > chess_bot_root_alpha))
			chess_bot_root_alpha = score;
		ChessBotOfferRootMove(piece, to_loc, promotion, score);
	}
	return (TRUE);
};

void(float completed_depth) ChessBotAcceptBestMove =
{
	chess_bot_completed_piece = chess_bot_best_piece;
	chess_bot_completed_dest = chess_bot_best_dest;
	chess_bot_completed_promotion = chess_bot_best_promotion;
	chess_bot_completed_score = chess_bot_best_score;
	chess_bot_completed_depth = completed_depth;
	ChessBotCommitPV();
};

// When even the first iteration ran out of budget, picks by static evaluation.
float() ChessBotSelectFallbackMove =
{
	local entity piece;
	local float i;
	local float to_loc;
	local float promotion;
	local float score;
	local float saved_work;
	local float saved_work_limit;

	saved_work = chess_bot_work;
	saved_work_limit = chess_bot_work_limit;
	ChessBotResetIteration();
	chess_bot_work = 0;
	chess_bot_work_limit = CHESS_BOT_FALLBACK_WORK_LIMIT;
	ChessBotClearPVRow(0);
	i = 0;
	while ((i < chess_bot_root_end))
	{
		score = chess_move_stack[i];
		ChessBotUnpackMove((score - (floor((score / CHESS_MOVE_CLASS)) * CHESS_MOVE_CLASS)));
		piece = chess_board[chess_next_from];
		to_loc = chess_next_to;
		promotion = chess_next_promotion;
		chess_bot_abort = FALSE;
		chess_move_top = chess_bot_root_end;
		chess_bot_mover_in_check = chess_bot_root_in_check;
		score = ChessBotScoreMove(chess_bot_side, piece, to_loc, promotion, 0, -100000, 100000, 0);
		if ((score != CHESS_BOT_INVALID))
			ChessBotOfferRootMove(piece, to_loc, promotion, score);
		i = (i + 1);
	}
	chess_bot_work = saved_work;
	chess_bot_work_limit = saved_work_limit;
	chess_bot_abort = FALSE;
	if ((chess_bot_best_piece == world))
		return (FALSE);
	ChessBotAcceptBestMove(0);
	return (TRUE);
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
		bprint(", nodes ");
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
	local float batch;
	local float processed;
	local float status;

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
	batch = ChessBotBatchSize();
	if ((chess_bot_iteration_depth > 1))
		batch = 2;
	processed = 0;
	status = TRUE;
	while (((processed < batch) && (status == TRUE)))
	{
		status = ChessBotProcessRootMove();
		processed = (processed + 1);
	}
	if ((status == -1))
	{
		if (cvar("botdebug"))
		{
			bprint("** Chess computer depth ");
			bprint(ftos(chess_bot_iteration_depth));
			bprint(" exceeded work budget ");
			bprint(ftos(chess_bot_work_limit));
			bprint("; using completed depth ");
			bprint(ftos(chess_bot_completed_depth));
			bprint("\n");
		}
		if ((chess_bot_completed_piece == world))
		{
			if ((chess_bot_best_piece != world))
				ChessBotAcceptBestMove(0);
			else if (!ChessBotSelectFallbackMove())
			{
				ChessBotFinishSearch();
				chess_bot_thinker = world;
				remove(self);
				return;
			}
			if (cvar("botdebug"))
				bprint("** Chess computer using legal fallback move\n");
			ChessBotFinishSearch();
		}
		else
			ChessBotFinishSearch();
		chess_bot_thinker = world;
		remove(self);
		return;
	}
	if ((status == 0))
	{
		if (cvar("botdebug"))
		{
			bprint("** Chess computer completed depth ");
			bprint(ftos(chess_bot_iteration_depth));
			bprint(" with ");
			bprint(ftos(chess_bot_root_legal));
			bprint(" legal root moves\n");
		}
		if ((chess_bot_best_piece != world))
			ChessBotAcceptBestMove(chess_bot_iteration_depth);
		if (((chess_bot_best_piece != world) && (chess_bot_iteration_depth < chess_bot_target_depth)))
		{
			chess_bot_iteration_depth = (chess_bot_iteration_depth + 1);
			ChessBotResetIteration();
			self.nextthink = (time + 0.01);
			return;
		}
		ChessBotFinishSearch();
		chess_bot_thinker = world;
		remove(self);
		return;
	}
	self.nextthink = (time + 0.01);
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
