// grapheme: which code points make up one character on screen.
// A practical subset of UAX #29: marks, emoji modifiers, ZWJ sequences and flags.

def ZWJ: u32 = 0x200d;

const marks: [_](u32, u32) = [
	(0x0300, 0x036f), (0x0483, 0x0489), (0x0591, 0x05bd), (0x05bf, 0x05bf),
	(0x05c1, 0x05c2), (0x05c4, 0x05c5), (0x05c7, 0x05c7), (0x0610, 0x061a),
	(0x064b, 0x065f), (0x0670, 0x0670), (0x06d6, 0x06dc), (0x06df, 0x06e4),
	(0x06e7, 0x06e8), (0x06ea, 0x06ed), (0x0900, 0x0903), (0x093a, 0x093c),
	(0x093e, 0x094f), (0x0951, 0x0957), (0x0962, 0x0963), (0x0981, 0x0983),
	(0x09bc, 0x09bc), (0x09be, 0x09d7), (0x0a01, 0x0a03), (0x0a3c, 0x0a51),
	(0x0b01, 0x0b03), (0x0b3c, 0x0b3c), (0x0b3e, 0x0b57), (0x0bbe, 0x0bcd),
	(0x0c3e, 0x0c56), (0x0cbc, 0x0cbc), (0x0cbe, 0x0cd6), (0x0d3b, 0x0d3c),
	(0x0d3e, 0x0d4d), (0x0e31, 0x0e31), (0x0e34, 0x0e3a), (0x0e47, 0x0e4e),
	(0x0eb1, 0x0eb1), (0x0eb4, 0x0ebc), (0x0ec8, 0x0ecd), (0x1ab0, 0x1aff),
	(0x1dc0, 0x1dff), (0x200c, 0x200d), (0x20d0, 0x20ff), (0x302a, 0x302f),
	(0x3099, 0x309a), (0xfe00, 0xfe0f), (0xfe20, 0xfe2f),
	// skin tones, tag characters (subdivision flags), variation selectors
	(0x1f3fb, 0x1f3ff), (0xe0020, 0xe007f), (0xe0100, 0xe01ef),
];

fn is_mark(r: u32) bool = {
	if (r < marks[0].0) {
		return false;
	};
	for (let m &.. marks) {
		if (r >= m.0 && r <= m.1) {
			return true;
		};
	};
	return false;
};

fn is_regional(r: u32) bool = r >= 0x1f1e6 && r <= 0x1f1ff;

// Start from a zeroed state at any character boundary.
export type state = struct {
	prev: u32,
	// regional indicators in the current character: a flag takes two
	flags: uint,
};

// Feeds the next code point; true when it belongs to the character before it.
export fn joins(s: *state, r: u32) bool = {
	let joined = false;
	// nothing attaches to a line break, a tab or other controls
	if (s.prev >= 0x20) {
		joined = is_mark(r)
			// ZWJ glues emoji together, but not the letter typed after it
			|| (s.prev == ZWJ && r >= 0x2300)
			|| (is_regional(r) && s.flags == 1);
	};
	if (!is_regional(r)) {
		s.flags = 0;
	} else {
		s.flags = if (joined) 2u else 1u;
	};
	s.prev = r;
	return joined;
};
