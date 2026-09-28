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
export fn insert_bytes(b: *buffer, at: size, data: []u8) void = {
	assert(at <= b.length, "buffer::insert_bytes: position is past the end of the text");
	if (len(data) == 0) {
		return;
	};

	const start = len(b.added);
	append(b.added, data...)!;
	const added = piece {
		src = source::ADDED,
		start = start,
		length = len(data),
	};

	const (idx, off) = locate(b, at);
	if (off == 0) {
		// Insertion at a piece boundary.
		if (idx > 0) {
			const prev = b.pieces[idx - 1];
			if (prev.src == source::ADDED && prev.start + prev.length == start) {
				b.pieces[idx - 1].length += len(data);
				b.length += len(data);
				reindex(b);
				return;
			};
		};
		if (idx == len(b.pieces)) {
			append(b.pieces, added)!;
		} else {
			insert(b.pieces[idx], added)!;
		};
	} else {
		// Insertion inside a piece: split it into two halves.
		const p = b.pieces[idx];
		const left = piece {
			src = p.src,
			start = p.start,
			length = off,
		};
		const right = piece {
			src = p.src,
			start = p.start + off,
			length = p.length - off,
		};
		b.pieces[idx] = left;
		// insert inserts one value at a time: first right, then added
		// at the same place, which yields left, added, right.
		insert(b.pieces[idx + 1], right)!;
		insert(b.pieces[idx + 1], added)!;
	};
	b.length += len(data);
	reindex(b);
};

// Removes n bytes starting at position at (at + n <= b.length).
export fn remove_bytes(b: *buffer, at: size, n: size) void = {
	assert(at + n <= b.length, "buffer::remove_bytes: range is past the end of the text");
	if (n == 0) {
		return;
	};

	// pos is the coordinate of the start of the current piece in the original text (before deletion).
	const end = at + n;
	let pos = 0z;
	let i = 0z;
	for (i < len(b.pieces) && pos < end) {
		const p = b.pieces[i];
		const pend = pos + p.length;
		if (pend <= at) {
			pos = pend;
			i += 1;
			continue;
		};

		// Which part of the piece [0, p.length) falls under the deletion.
		let cut_from = 0z;
		if (at > pos) {
			cut_from = at - pos;
		};
		let cut_to = p.length;
		if (end < pend) {
			cut_to = end - pos;
		};

		if (cut_from == 0 && cut_to == p.length) {
			// The piece is deleted entirely; the next one takes its place.
			delete(b.pieces[i]);
		} else if (cut_from == 0) {
			// Cut off the head.
			b.pieces[i].start += cut_to;
			b.pieces[i].length -= cut_to;
			i += 1;
		} else if (cut_to == p.length) {
			// Cut off the tail.
			b.pieces[i].length = cut_from;
			i += 1;
		} else {
			// Cut out the middle: the piece splits into two.
			b.pieces[i] = piece {
				src = p.src,
				start = p.start,
				length = cut_from,
			};
			insert(b.pieces[i + 1], piece {
				src = p.src,
				start = p.start + cut_to,
				length = p.length - cut_to,
			})!;
			i += 2;
		};
		pos = pend;
	};

	b.length -= n;
	reindex(b);
};

// Appends the bytes of range [start, end) to out.