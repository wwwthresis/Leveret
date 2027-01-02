use grapheme;

// Cursor and deletion move by whole characters as seen on screen. next_char/prev_char stay
// per code point for those who count that way (compiler columns).

fn rune_at(b: *buffer, off: size) u32 = {
	const c = byte_at(b, off);
	let n = 0z;
	let r = c: u32;
	if (c >= 0xf0) {
		n = 3;
		r = (c & 0x07): u32;
	} else if (c >= 0xe0) {
		n = 2;
		r = (c & 0x0f): u32;
	} else if (c >= 0xc0) {
		n = 1;
		r = (c & 0x1f): u32;
	};
	for (let k = 1z; k <= n && off + k < b.length; k += 1) {
		r = (r << 6) | (byte_at(b, off + k) & 0x3f): u32;
	};
	return r;
};

// Start of the next character (b.length at the end of the text).
export fn next_cluster(b: *buffer, off: size) size = {
	if (off >= b.length) {
		return b.length;
	};
	let s = grapheme::state { ... };
	grapheme::joins(&s, rune_at(b, off));
	let p = next_char(b, off);
	for (p < b.length && grapheme::joins(&s, rune_at(b, p))) {
		p = next_char(b, p);
	};
	return p;
};

// Start of the character that ends at off.
export fn prev_cluster(b: *buffer, off: size) size = {
	let p = prev_char(b, off);
	// back up to a code point that cannot be inside a cluster, then walk forward
	for (p > 0) {
		const q = prev_char(b, p);
		let s = grapheme::state { ... };
		grapheme::joins(&s, rune_at(b, q));
		if (!grapheme::joins(&s, rune_at(b, p))) {
			break;
		};
		p = q;
	};
	for (true) {
		const n = next_cluster(b, p);
		if (n >= off) {
			break;
		};
		p = n;
	};
	return p;
};

@test fn clusters_both_ways() void = {
	// e + accent, a flag, CRLF, x
	let b = new();
	insert_bytes(&b, 0, bytes_of("e\u0301\U0001f1f7\U0001f1fa\r\nx"));
	defer finish(&b);
	const stops: [_]size = [0, 3, 11, 13, 14];
	for (let i = 0z; i + 1 < len(stops); i += 1) {
		assert(next_cluster(&b, stops[i]) == stops[i + 1]);
		assert(prev_cluster(&b, stops[i + 1]) == stops[i]);
	};
};
