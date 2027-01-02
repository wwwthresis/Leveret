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
	// Kept up to date per edit: only the entries after the edit move.
	line_starts: []size,
	// Piece the last lookup ended in and where it starts: reading or typing stays near
	// the previous spot, so the next lookup walks a few pieces instead of all of them.
	hint_i: size,
	hint_pos: size,
};

// Creates an empty buffer.
export fn new() buffer = {
	let b = buffer {
		original = [],
		added = [],
		pieces = [],
		length = 0,
		line_starts = [],
		hint_i = 0,
		hint_pos = 0,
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
	b.hint_i = 0;
	b.hint_pos = 0;
	if (off == 0) {
		// Insertion at a piece boundary.
		if (idx > 0) {
			const prev = b.pieces[idx - 1];
			if (prev.src == source::ADDED && prev.start + prev.length == start) {
				b.pieces[idx - 1].length += len(data);
				b.length += len(data);
				lines_inserted(b, at, data);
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
	lines_inserted(b, at, data);
};

// Removes n bytes starting at position at (at + n <= b.length).
export fn remove_bytes(b: *buffer, at: size, n: size) void = {
	assert(at + n <= b.length, "buffer::remove_bytes: range is past the end of the text");
	if (n == 0) {
		return;
	};

	// pos is the coordinate of the start of the current piece in the original text (before deletion).
	const end = at + n;
	let (i, off) = locate(b, at);
	let pos = at - off;
	b.hint_i = 0;
	b.hint_pos = 0;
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
	lines_removed(b, at, n);
};

// Appends the bytes of range [start, end) to out.
export fn slice_into(b: *buffer, start: size, end: size, out: *[]u8) void = {
	assert(start <= end && end <= b.length, "buffer::slice_into: bad range");
	// append accepts only a name or a field, not *out, so we work
	// with a local copy of the slice header and write it back at the end.
	let acc = *out;
	if (start == end) {
		return;
	};
	const (first, skip) = locate(b, start);
	let pos = start - skip;
	for (let i = first; i < len(b.pieces) && pos < end; i += 1) {
		const p = b.pieces[i];
		const pend = pos + p.length;
		if (pend > start) {
			let from = 0z;
			if (start > pos) {
				from = start - pos;
			};
			let to = p.length;
			if (end < pend) {
				to = end - pos;
			};
			const data = piece_bytes(b, p);
			append(acc, data[from..to]...)!;
		};
		pos = pend;
	};
	*out = acc;
};

// The whole text as one new slice (it must be freed with free).
export fn to_bytes(b: *buffer) []u8 = {
	let out: []u8 = [];
	slice_into(b, 0, b.length, &out);
	return out;
};

// Byte at position i.
export fn byte_at(b: *buffer, i: size) u8 = {
	assert(i < b.length, "buffer::byte_at: position is past the end of the text");
	const (k, off) = locate(b, i);
	return piece_bytes(b, b.pieces[k])[off];
};

export fn line_count(b: *buffer) size = len(b.line_starts);

export fn line_start(b: *buffer, n: size) size = b.line_starts[n];

// End of line n without the newline (a \r before \n is not part of the text either).
export fn line_end(b: *buffer, n: size) size = {
	if (n + 1 < len(b.line_starts)) {
		const nl = b.line_starts[n + 1] - 1;
		if (nl > b.line_starts[n] && byte_at(b, nl - 1) == 13) {
			return nl - 1;
		};
		return nl;
	};
	return b.length;
};

// Number of the line that contains position off (off == b.length is the last line).
export fn line_of(b: *buffer, off: size) size = {
	// Invariant: line_starts[lo] <= off, and hi lies outside the answer.
	let lo = 0z;
	let hi = len(b.line_starts);
	for (hi - lo > 1) {
		const mid = lo + (hi - lo) / 2;
		if (b.line_starts[mid] <= off) {
			lo = mid;
		} else {
			hi = mid;
		};
	};
	return lo;
};

// Start of the previous UTF-8 character (returns 0 for off == 0).
export fn prev_char(b: *buffer, off: size) size = {
	if (off == 0) {
		return 0;
	};
	// \r\n counts as one character.
	if (off >= 2 && byte_at(b, off - 1) == NL && byte_at(b, off - 2) == 13) {
		return off - 2;
	};
	let n = off - 1;
	for (n > 0 && (byte_at(b, n) & 0xC0) == 0x80) {
		n -= 1;
	};
	return n;
};

// Start of the next UTF-8 character (returns b.length at the end of the text).
export fn next_char(b: *buffer, off: size) size = {
	if (off >= b.length) {
		return b.length;
	};
	if (byte_at(b, off) == 13 && off + 1 < b.length && byte_at(b, off + 1) == NL) {
		return off + 2;
	};
	let n = off + 1;
	for (n < b.length && (byte_at(b, n) & 0xC0) == 0x80) {
		n += 1;
	};
	return n;
};

// Finds the piece containing position at, and the offset within it. Starts from the piece
// of the previous lookup when that is closer than the beginning.
fn locate(b: *buffer, at: size) (size, size) = {
	let i = 0z;
	let pos = 0z;
	if (b.hint_i < len(b.pieces) && b.hint_pos <= at) {
		i = b.hint_i;
		pos = b.hint_pos;
	} else if (b.hint_i < len(b.pieces) && b.hint_pos - at < at) {
		// the target is behind the hint but nearer to it than to the start
		i = b.hint_i;
		pos = b.hint_pos;
		for (i > 0 && pos > at) {
			i -= 1;
			pos -= b.pieces[i].length;
		};
	};
	for (i < len(b.pieces)) {
		const n = b.pieces[i].length;
		if (at < pos + n) {
			b.hint_i = i;
			b.hint_pos = pos;
			return (i, at - pos);
		};
		pos += n;
		i += 1;
	};
	return (len(b.pieces), 0z);
};

fn piece_bytes(b: *buffer, p: piece) []u8 = {
	if (p.src == source::ORIGINAL) {
		return b.original[p.start..p.start + p.length];
	};
	return b.added[p.start..p.start + p.length];
};

// Builds the line start index from scratch (for a new buffer).
fn reindex(b: *buffer) void = {
	delete(b.line_starts[..]);
	append(b.line_starts, 0z)!;
	let pos = 0z;
	for (let i = 0z; i < len(b.pieces); i += 1) {
		const data = piece_bytes(b, b.pieces[i]);
		for (let j = 0z; j < len(data); j += 1) {
			if (data[j] == NL) {
				append(b.line_starts, pos + j + 1)!;
			};
		};
		pos += len(data);
	};
};

// The text of data went in at position at: lines starting after it move, new ones appear.
fn lines_inserted(b: *buffer, at: size, data: []u8) void = {
	const li = line_of(b, at);
	for (let i = li + 1; i < len(b.line_starts); i += 1) {
		b.line_starts[i] += len(data);
	};
	let fresh: []size = [];
	defer free(fresh);
	for (let j = 0z; j < len(data); j += 1) {
		if (data[j] == NL) {
			append(fresh, at + j + 1)!;
		};
	};
	if (len(fresh) > 0) {
		insert(b.line_starts[li + 1], fresh...)!;
	};
};

// n bytes at position at went away: lines whose break was inside vanish, the rest move up.
fn lines_removed(b: *buffer, at: size, n: size) void = {
	// a line starts at s when the break is at s - 1
	const lo = line_of(b, at) + 1;
	let hi = lo;
	for (hi < len(b.line_starts) && b.line_starts[hi] <= at + n) {
		hi += 1;
	};
	delete(b.line_starts[lo..hi]);
	for (let i = lo; i < len(b.line_starts); i += 1) {
		b.line_starts[i] -= n;
	};
};

// ---- tests: hare test buffer ----

fn bytes_of(s: str) []u8 = strings::toutf8(s);

fn content_is(b: *buffer, want: str) bool = {
	const got = to_bytes(b);
	defer free(got);
	return bytes::equal(got, bytes_of(want));
};

@test fn insert_and_remove() void = {
	let b = new();
	defer finish(&b);
	insert_bytes(&b, 0, bytes_of("hello"));
	insert_bytes(&b, 5, bytes_of(" world"));
	assert(content_is(&b, "hello world"));
	insert_bytes(&b, 5, bytes_of(","));
	assert(content_is(&b, "hello, world"));
	remove_bytes(&b, 5, 1);
	assert(content_is(&b, "hello world"));
	remove_bytes(&b, 0, 6);
	assert(content_is(&b, "world"));
	remove_bytes(&b, 0, 5);
	assert(content_is(&b, ""));
	assert(b.length == 0);
};

@test fn remove_across_pieces() void = {
	let data: []u8 = [];
	append(data, bytes_of("0123456789")...)!;
	let b = from_bytes(data);
	defer finish(&b);
	insert_bytes(&b, 5, bytes_of("abc"));
	assert(content_is(&b, "01234abc56789"));
	remove_bytes(&b, 3, 7);
	assert(content_is(&b, "012789"));
};

@test fn lines() void = {
	let b = new();
	defer finish(&b);
	assert(line_count(&b) == 1);
	insert_bytes(&b, 0, bytes_of("ab\n\ncde"));
	assert(line_count(&b) == 3);
	assert(line_start(&b, 1) == 3);
	assert(line_end(&b, 0) == 2);
	assert(line_end(&b, 1) == 3);
	assert(line_end(&b, 2) == 7);
	assert(line_of(&b, 0) == 0);
	assert(line_of(&b, 2) == 0);
	assert(line_of(&b, 3) == 1);
	assert(line_of(&b, 4) == 2);
	assert(line_of(&b, 7) == 2);
};

@test fn utf8_steps() void = {
	let b = new();
	defer finish(&b);
	insert_bytes(&b, 0, bytes_of("aαb"));
	assert(b.length == 4);
	assert(next_char(&b, 1) == 3);
	assert(prev_char(&b, 3) == 1);
	assert(next_char(&b, 4) == 4);
	assert(prev_char(&b, 0) == 0);
};

@test fn crlf_is_one_character() void = {
	let b = new();
	defer finish(&b);
	insert_bytes(&b, 0, bytes_of("ab\r\ncd\r\n"));
	assert(line_count(&b) == 3);
	assert(line_end(&b, 0) == 2);
	assert(line_start(&b, 1) == 4);
	assert(next_char(&b, 2) == 4);
	assert(prev_char(&b, 4) == 2);
	// A lone \r is an ordinary character.
	let c = new();
	defer finish(&c);
	insert_bytes(&c, 0, bytes_of("a\rb\n"));
	assert(line_end(&c, 0) == 3);
	assert(next_char(&c, 1) == 2);
};

// The incremental line index must always equal a fresh scan, whatever the edits.
@test fn line_index_follows_edits() void = {
	let b = new();
	insert_bytes(&b, 0, bytes_of("alpha\nbeta\n\ngamma\ndelta"));
	defer finish(&b);
	const bits = ["x", "\n", "ab\ncd\n", "\n\n", "é\n", "tail"];
	let seed = 12345u64;
	for (let round = 0z; round < 600; round += 1) {
		seed = seed * 6364136223846793005u64 + 1442695040888963407u64;
		const r = (seed >> 33): size;
		if (r % 3 != 0 || b.length == 0) {
			insert_bytes(&b, (r / 7) % (b.length + 1), bytes_of(bits[(r / 3) % len(bits)]));
		} else {
			const at = (r / 7) % b.length;
			let n = (r / 11) % 9;
			if (at + n > b.length) {
				n = b.length - at;
			};
			remove_bytes(&b, at, n);
		};
		let got: []size = [];
		append(got, b.line_starts...)!;
		defer free(got);
		reindex(&b);
		assert(len(got) == len(b.line_starts));
		for (let i = 0z; i < len(got); i += 1) {
			assert(got[i] == b.line_starts[i]);
		};
		// reads through the hint agree with the full copy
		const all = to_bytes(&b);
		defer free(all);
		const k = (r / 13) % (b.length + 1);
		if (k < b.length) {
			assert(byte_at(&b, k) == all[k]);
		};
	};
};
