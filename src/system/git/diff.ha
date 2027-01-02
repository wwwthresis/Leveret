// Line diff for the gutter: what changed between a file's base text and the buffer.

use bytes;
use fmt;
use strings;

// A line inside a text: byte range without the line ending, plus a hash for cheap compares.
export type line = struct {
	start: size,
	end: size,
	hash: u64,
};

// A changed block. Lines are counted from 0; a pure insertion has old_len 0, a pure
// deletion has new_len 0 (new_start is then the line the removed text used to precede).
export type hunk = struct {
	old_start: size,
	old_len: size,
	new_start: size,
	new_len: size,
};

export type edit = enum u8 {
	ADDED,
	MODIFIED,
	DELETED,
};

export fn edit_of(h: hunk) edit = {
	if (h.old_len == 0) {
		return edit::ADDED;
	};
	if (h.new_len == 0) {
		return edit::DELETED;
	};
	return edit::MODIFIED;
};

// Past this many differing lines the exact diff is not worth its memory: the rest of
// the file is reported as one block.
def MAX_EDITS: int = 1500;

fn fnv(b: []u8) u64 = {
	let h = 14695981039346656037u64;
	for (let c .. b) {
		h ^= c: u64;
		h *= 1099511628211u64;
	};
	return h;
};

// Splits text into lines. CR before LF is not part of the line, so CRLF files compare
// equal to their LF twins. A final line without a newline still counts.
export fn lines(text: []u8) []line = {
	let out: []line = [];
	let at = 0z;
	for (at < len(text)) {
		let end = at;
		for (end < len(text) && text[end] != '\n') {
			end += 1;
		};
		let e = end;
		if (e > at && text[e - 1] == '\r') {
			e -= 1;
		};
		append(out, line { start = at, end = e, hash = fnv(text[at..e]) })!;
		at = end + 1;
	};
	return out;
};

fn same(at: []u8, a: line, bt: []u8, b: line) bool =
	a.hash == b.hash && bytes::equal(at[a.start..a.end], bt[b.start..b.end]);

// The text of count lines starting at from, joined with "\n" and without a trailing one.
// Borrows from text.
export fn slice_lines(text: []u8, from: size, count: size) []u8 = {
	if (count == 0) {
		return text[..0];
	};
	const ls = lines(text);
	defer free(ls);
	if (from >= len(ls)) {
		return text[..0];
	};
	let last = from + count - 1;
	if (last >= len(ls)) {
		last = len(ls) - 1;
	};
	return text[ls[from].start..ls[last].end];
};

// Compares old with new and returns the changed blocks in order. The caller frees the slice.
export fn diff(old: []u8, new: []u8) []hunk = {
	const a = lines(old);
	defer free(a);
	const b = lines(new);
	defer free(b);
	return diff_lines(old, a, new, b);
};

export fn diff_lines(old: []u8, a: []line, new: []u8, b: []line) []hunk = {
	let out: []hunk = [];

	// Equal beginnings and ends are the common case and cost nothing.
	let p = 0z;
	for (p < len(a) && p < len(b) && same(old, a[p], new, b[p])) {
		p += 1;
	};
	let s = 0z;
	for (s < len(a) - p && s < len(b) - p
			&& same(old, a[len(a) - 1 - s], new, b[len(b) - 1 - s])) {
		s += 1;
	};
	const n = len(a) - p - s;
	const m = len(b) - p - s;
	if (n == 0 && m == 0) {
		return out;
	};
	if (n == 0 || m == 0) {
		append(out, hunk { old_start = p, old_len = n, new_start = p, new_len = m })!;
		return out;
	};

	const ni = n: int;
	const mi = m: int;
	const max = if (ni + mi > MAX_EDITS) MAX_EDITS else ni + mi;
	const off = max + 1;
	let v = alloc([0...], ((2 * max + 3): size))!;
	defer free(v);
	// v as it was at the start of every round, for walking the path back
	let trace: [][]int = [];
	defer {
		for (let t .. trace) {
			free(t);
		};
		free(trace);
	};

	let found = -1;
	for (let d = 0; d <= max && found < 0; d += 1) {
		let snap: []int = [];
		append(snap, v[((off - d - 1): size)..((off + d + 2): size)]...)!;
		append(trace, snap)!;
		for (let k = -d; k <= d; k += 2) {
			let x = 0;
			if (k == -d || (k != d && v[((off + k - 1): size)] < v[((off + k + 1): size)])) {
				x = v[((off + k + 1): size)];
			} else {
				x = v[((off + k - 1): size)] + 1;
			};
			let y = x - k;
			for (x < ni && y < mi && same(old, a[p + (x: size)], new, b[p + (y: size)])) {
				x += 1;
				y += 1;
			};
			v[((off + k): size)] = x;
			if (x >= ni && y >= mi) {
				found = d;
				break;
			};
		};
	};

	if (found < 0) {
		// too different to be worth the exact answer
		append(out, hunk { old_start = p, old_len = n, new_start = p, new_len = m })!;
		return out;
	};

	let del = alloc([false...], n)!;
	defer free(del);
	let ins = alloc([false...], m)!;
	defer free(ins);
	let x = ni;
	let y = mi;
	for (let d = found; d > 0; d -= 1) {
		const snap = trace[(d: size)];
		const k = x - y;
		let pk = 0;
		if (k == -d || (k != d && snap[((k - 1 + d + 1): size)] < snap[((k + 1 + d + 1): size)])) {
			pk = k + 1;
		} else {
			pk = k - 1;
		};
		const px = snap[((pk + d + 1): size)];
		const py = px - pk;
		for (x > px && y > py) {
			x -= 1;
			y -= 1;
		};
		if (x == px) {
			ins[(py: size)] = true;
		} else {
			del[(px: size)] = true;
		};
		x = px;
		y = py;
	};

	let i = 0z;
	let j = 0z;
	for (i < n || j < m) {
		if (i < n && j < m && !del[i] && !ins[j]) {
			i += 1;
			j += 1;
			continue;
		};
		const i0 = i;
		const j0 = j;
		for (i < n && del[i]) {
			i += 1;
		};
		for (j < m && ins[j]) {
			j += 1;
		};
		if (i == i0 && j == j0) {
			break;
		};
		append(out, hunk { old_start = p + i0, old_len = i - i0, new_start = p + j0, new_len = j - j0 })!;
	};
	return out;
};

fn hk(h: hunk, os: size, ol: size, ns: size, nl: size) bool =
	h.old_start == os && h.old_len == ol && h.new_start == ns && h.new_len == nl;

fn t(old: str, new: str) []hunk = diff(strings::toutf8(old), strings::toutf8(new));

@test fn diff_shapes() void = {
	let h = t("a\nb\nc\n", "a\nb\nc\n");
	assert(len(h) == 0);
	free(h);

	h = t("a\nb\nc\n", "a\nb\nx\nc\n");
	assert(len(h) == 1);
	assert(hk(h[0], 2, 0, 2, 1));
	assert(edit_of(h[0]) == edit::ADDED);
	free(h);

	h = t("a\nb\nc\n", "a\nc\n");
	assert(len(h) == 1);
	assert(hk(h[0], 1, 1, 1, 0));
	assert(edit_of(h[0]) == edit::DELETED);
	free(h);

	h = t("a\nb\nc\nd\ne\n", "a\nB\nc\nd\nE\nf\n");
	assert(len(h) == 2);
	assert(hk(h[0], 1, 1, 1, 1));
	assert(hk(h[1], 4, 1, 4, 2));
	assert(edit_of(h[1]) == edit::MODIFIED);
	free(h);

	// crlf does not count as a change
	h = t("a\nb\n", "a\r\nb\r\n");
	assert(len(h) == 0);
	free(h);

	// from nothing to something and back
	h = t("", "x\ny\n");
	assert(len(h) == 1 && h[0].new_len == 2 && h[0].old_len == 0);
	free(h);
	h = t("x\ny\n", "");
	assert(len(h) == 1 && h[0].old_len == 2 && h[0].new_len == 0);
	free(h);
};

@test fn diff_text_slices() void = {
	const text = strings::toutf8("one\ntwo\nthree\n");
	assert(bytes::equal(slice_lines(text, 1, 2), strings::toutf8("two\nthree")));
	assert(len(slice_lines(text, 1, 0)) == 0);
	assert(len(slice_lines(text, 9, 1)) == 0);
};

@test fn diff_big_and_shuffled() void = {
	// a long file with edits far apart, and one with everything different
	let a: []u8 = [];
	defer free(a);
	let b: []u8 = [];
	defer free(b);
	for (let i = 0z; i < 3000; i += 1) {
		const s = fmt::asprintf("line {}\n", i)!;
		defer free(s);
		append(a, strings::toutf8(s)...)!;
		if (i == 10 || i == 2000) {
			append(b, strings::toutf8("changed\n")...)!;
		} else {
			append(b, strings::toutf8(s)...)!;
		};
	};
	let h = diff(a, b);
	assert(len(h) == 2);
	assert(h[0].new_start == 10 && h[1].new_start == 2000);
	free(h);

	let c: []u8 = [];
	defer free(c);
	for (let i = 0z; i < 3000; i += 1) {
		const s = fmt::asprintf("other {}\n", i)!;
		defer free(s);
		append(c, strings::toutf8(s)...)!;
	};
	h = diff(a, c);
	assert(len(h) >= 1);
	free(h);
};
