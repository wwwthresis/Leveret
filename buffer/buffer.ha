// buffer: a text buffer on a piece table.

use bytes;
use strings;

def NL: u8 = 10;

export type source = enum u8 {
	ORIGINAL,
	ADDED,
};

export type piece = struct {
	src: source,
	start: size,
	length: size,
};

export type buffer = struct {
	original: []u8,
	added: []u8,
	pieces: []piece,
	// Length of the whole text in bytes.
	length: size,
	// Offsets of line starts. Always contains at least one element (0).
	// Recomputed entirely after every edit, which is O(text length).
	line_starts: []size,
};

// Creates an empty buffer.
export fn new() buffer = {
	let b = buffer {
		original = [],
		added = [],
		pieces = [],
		length = 0,
		line_starts = [],
	};
	reindex(&b);
	return b;
};

// Creates a buffer from ready-made bytes. The buffer takes data (finish will free it).
export fn from_bytes(data: []u8) buffer = {
	let b = new();
	b.original = data;
	if (len(data) > 0) {
		append(b.pieces, piece {
			src = source::ORIGINAL,
			start = 0,
			length = len(data),
		})!;
	};
	b.length = len(data);
	reindex(&b);
	return b;
};

// Frees the buffer's memory.
export fn finish(b: *buffer) void = {
	free(b.original);
	free(b.added);
	free(b.pieces);
	free(b.line_starts);
};

// Inserts data at position at (at <= b.length).