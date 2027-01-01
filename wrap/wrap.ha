use grapheme;
use strings;

// Soft wrap on a grid of character cells. Pixels are the view's business, this only decides
// where a line may be cut.

// Cells a character takes: 0 for marks that attach to the previous one, 2 for wide ones.
export fn cells(r: u32) size = {
	if (r < 0x300) {
		return 1;
	};
	if ((r >= 0x300 && r <= 0x36f) || r == 0x200b || r == 0x200d || (r >= 0xfe00 && r <= 0xfe0f)) {
		return 0;
	};
	if ((r >= 0x1100 && r <= 0x115f) || (r >= 0x2e80 && r <= 0xa4cf) || (r >= 0xac00 && r <= 0xd7a3)
			|| (r >= 0xf900 && r <= 0xfaff) || (r >= 0xfe30 && r <= 0xfe6f) || (r >= 0xff00 && r <= 0xff60)
			|| (r >= 0xffe0 && r <= 0xffe6) || (r >= 0x1f300 && r <= 0x1f64f) || (r >= 0x1f900 && r <= 0x1f9ff)
			|| (r >= 0x20000 && r <= 0x3fffd)) {
		return 2;
	};
	return 1;
};

// Decodes the character at i: (code point, byte length). Broken bytes count as one character.
fn decode(s: []u8, i: size) (u32, size) = {
	const c = s[i];
	let n = 1z;
	let r = c: u32;
	if (c >= 0xf0) {
		n = 4;
		r = (c & 0x07): u32;
	} else if (c >= 0xe0) {
		n = 3;
		r = (c & 0x0f): u32;
	} else if (c >= 0xc0) {
		n = 2;
		r = (c & 0x1f): u32;
	} else {
		return (r, 1);
	};
	if (i + n > len(s)) {
		return (0xfffd, 1);
	};
	for (let k = 1z; k < n; k += 1) {
		if (s[i + k] & 0xc0 != 0x80) {
			return (0xfffd, 1);
		};
		r = (r << 6) | (s[i + k] & 0x3f): u32;
	};
	return (r, n);
};

// Rows the text takes at `cols` cells per row. When `starts` is given, the byte offset where each
// row after the first begins is appended to it. Words move whole to the next row, a word longer than
// a row is cut. A trailing CR is ignored, tabs advance to multiples of `tab`.
export fn rows(text: []u8, cols: size, tab: size, starts: nullable *[]size) size = {
	let n = len(text);
	if (n > 0 && text[n - 1] == 13) {
		n -= 1;
	};
	if (cols == 0 || n <= 1) {
		return 1;
	};
	let count = 1z;
	// column from the start of the line, and where the current row began
	let col = 0z;
	let row_col = 0z;
	let row_at = 0z;
	// the last place a row may start at: just after a space or tab
	let brk_at = 0z;
	let brk_col = 0z;
	let have_brk = false;
	// start of the current character, a row is never cut inside one
	let at_c = 0z;
	let col_c = 0z;
	let g = grapheme::state { ... };
	let i = 0z;
	for (i < n) {
		const (r, w) = decode(text, i);
		const space = r == 32 || r == 9;
		let adv = cells(r);
		if (r == 9) {
			adv = tab - col % tab;
		};
		if (!grapheme::joins(&g, r)) {
			at_c = i;
			col_c = col;
		};
		// a space that does not fit hangs at the end of its row
		if (!space && col + adv - row_col > cols && col_c > row_col) {
			let at = at_c;
			let at_col = col_c;
			if (have_brk && brk_at > row_at) {
				at = brk_at;
				at_col = brk_col;
			};
			match (starts) {
			case let s: *[]size =>
				let list = *s;
				append(list, at)!;
				*s = list;
			case null => void;
			};
			count += 1;
			row_at = at;
			row_col = at_col;
			have_brk = false;
		};
		col += adv;
		i += w;
		if (space) {
			brk_at = i;
			brk_col = col;
			have_brk = true;
		};
	};
	return count;
};

fn breaks(s: str, cols: size) []size = {
	let out: []size = [];
	rows(strings::toutf8(s), cols, 4, &out);
	return out;
};

@test fn short_line_is_one_row() void = {
	const b = breaks("hello world", 20);
	defer free(b);
	assert(len(b) == 0);
	assert(rows(strings::toutf8(""), 10, 4, null) == 1);
	assert(rows(strings::toutf8("x"), 1, 4, null) == 1);
};

@test fn words_move_whole() void = {
	// "aaa bbb ccc": 8 cells fit "aaa bbb " (the space hangs), "ccc" goes down
	const b = breaks("aaa bbb ccc", 7);
	defer free(b);
	assert(len(b) == 1 && b[0] == 8);
	const c = breaks("aaa bbb ccc ddd", 4);
	defer free(c);
	assert(len(c) == 3 && c[0] == 4 && c[1] == 8 && c[2] == 12);
};

@test fn long_word_is_cut() void = {
	const b = breaks("abcdefghij", 4);
	defer free(b);
	assert(len(b) == 2 && b[0] == 4 && b[1] == 8);
	// a long word after a short one: the short one stays, the long one starts a row and is cut
	const c = breaks("ab cdefghij", 4);
	defer free(c);
	assert(len(c) == 2 && c[0] == 3 && c[1] == 7);
};

@test fn tabs_take_their_stops() void = {
	// tab from column 1 reaches 4: "a\tb" is 5 cells, so at 4 cells "b" goes down
	const b = breaks("a\tbc", 4);
	defer free(b);
	assert(len(b) == 1 && b[0] == 2);
};

@test fn wide_characters_take_two() void = {
	// each ideograph is 3 bytes and 2 cells: three of them need 6 cells
	const b = breaks("日本語", 4);
	defer free(b);
	assert(len(b) == 1 && b[0] == 6);
	// a combining mark does not move the column
	const c = breaks("e\u0301e\u0301", 2);
	defer free(c);
	assert(len(c) == 0);
};

@test fn clusters_stay_whole() void = {
	// a flag is two code points of 4 bytes: at 3 cells the second flag moves down whole
	const b = breaks("\U0001f1f7\U0001f1fa\U0001f1ef\U0001f1f5", 3);
	defer free(b);
	assert(len(b) == 1 && b[0] == 8);
};

@test fn crlf_and_broken_bytes() void = {
	const b = breaks("abcd\r", 4);
	defer free(b);
	assert(len(b) == 0);
	const bad: []u8 = [0xe6, 0x97, 0x41, 0xff, 0xc3];
	let out: []size = [];
	defer free(out);
	assert(rows(bad, 2, 4, &out) >= 1);
};

// Whatever the text, rows are cut on character boundaries, in order, and never past the end.
@test fn breaks_are_sane() void = {
	const samples = [
		"the quick brown fox jumps over the lazy dog and keeps running",
		"\t\tindented\twith\ttabs and a veryveryveryverylongword inside",
		"日本語のテキスト and english mixed 日本語",
		"    ",
		"a  b   c    d     e",
	];
	for (let s .. samples) {
		for (let cols = 1z; cols < 30; cols += 1) {
			const text = strings::toutf8(s);
			let out: []size = [];
			defer free(out);
			const n = rows(text, cols, 4, &out);
			assert(n == len(out) + 1);
			let prev = 0z;
			for (let at .. out) {
				assert(at > prev && at < len(text));
				assert(text[at] & 0xc0 != 0x80);
				prev = at;
			};
		};
	};
};
