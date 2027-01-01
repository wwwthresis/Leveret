// The encodings a file can be in. Inside the editor everything is UTF-8; these
// convert on the way in and back on the way out without losing a byte.

use bytes;

export type kind = enum u8 {
	UTF8,
	UTF8_BOM,
	UTF16LE,
	UTF16BE,
	CP1251,
	CP1252,
};

// a character the target encoding has no byte for
export type unmappable = !rune;

const BOM8: [3]u8 = [0xef, 0xbb, 0xbf];
const BOM16LE: [2]u8 = [0xff, 0xfe];
const BOM16BE: [2]u8 = [0xfe, 0xff];

// 0x80..0xbf, the rest of Windows-1251 is the Russian alphabet in order
const cp1251: [_]u16 = [
	0x0402, 0x0403, 0x201a, 0x0453, 0x201e, 0x2026, 0x2020, 0x2021,
	0x20ac, 0x2030, 0x0409, 0x2039, 0x040a, 0x040c, 0x040b, 0x040f,
	0x0452, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
	0x0098, 0x2122, 0x0459, 0x203a, 0x045a, 0x045c, 0x045b, 0x045f,
	0x00a0, 0x040e, 0x045e, 0x0408, 0x00a4, 0x0490, 0x00a6, 0x00a7,
	0x0401, 0x00a9, 0x0404, 0x00ab, 0x00ac, 0x00ad, 0x00ae, 0x0407,
	0x00b0, 0x00b1, 0x0406, 0x0456, 0x0491, 0x00b5, 0x00b6, 0x00b7,
	0x0451, 0x2116, 0x0454, 0x00bb, 0x0458, 0x0405, 0x0455, 0x0457,
];

// 0x80..0x9f, the rest of Windows-1252 matches Unicode
const cp1252: [_]u16 = [
	0x20ac, 0x0081, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
	0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008d, 0x017d, 0x008f,
	0x0090, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
	0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x009d, 0x017e, 0x0178,
];

export fn name(k: kind) str = {
	switch (k) {
	case kind::UTF8 => return "UTF-8";
	case kind::UTF8_BOM => return "UTF-8 BOM";
	case kind::UTF16LE => return "UTF-16 LE";
	case kind::UTF16BE => return "UTF-16 BE";
	case kind::CP1251 => return "Windows-1251";
	case kind::CP1252 => return "Windows-1252";
	};
};

// A broken or unknown file comes out as UTF8, which passes the bytes through untouched.
export fn detect(data: []u8) kind = {
	if (bytes::hasprefix(data, BOM8)) {
		return kind::UTF8_BOM;
	};
	const le = bytes::hasprefix(data, BOM16LE);
	if (le || bytes::hasprefix(data, BOM16BE)) {
		const k = if (le) kind::UTF16LE else kind::UTF16BE;
		return if (lossless(data, k)) k else kind::UTF8;
	};

	let good = 0z, bad = 0z, pairs = 0z, high = 0z;
	for (let i = 0z; i < len(data)) {
		if (data[i] == 0) {
			return kind::UTF8; // binary
		};
		const (_, n) = next(data, i);
		if (n == 0) {
			bad += 1;
		} else if (n > 1) {
			good += 1;
		};
		if (data[i] >= 0x80) {
			high += 1;
			if (i > 0 && data[i - 1] >= 0x80) {
				pairs += 1;
			};
		};
		i += if (n == 0) 1z else n;
	};
	// a few stray bytes in real UTF-8 are damage, not another encoding
	if (bad == 0 || good > bad) {
		return kind::UTF8;
	};
	// Russian words are runs of high bytes, accents in western text stand alone
	return if (pairs * 2 >= high) kind::CP1251 else kind::CP1252;
};

// Whether decoding and encoding again gives the same bytes.
export fn lossless(data: []u8, k: kind) bool = {
	const text = decode(data, k);
	defer free(text);
	match (encode(text, k)) {
	case let back: []u8 =>
		defer free(back);
		return bytes::equal(back, data);
	case unmappable =>
		return false;
	};
};

// The UTF-8 text of data (caller frees).
export fn decode(data: []u8, k: kind) []u8 = {
	let out: []u8 = [];
	switch (k) {
	case kind::UTF8 =>
		append(out, data...)!;
	case kind::UTF8_BOM =>
		const from = if (bytes::hasprefix(data, BOM8)) 3z else 0z;
		append(out, data[from..]...)!;
	case kind::UTF16LE, kind::UTF16BE =>
		const le = k == kind::UTF16LE;
		let i = if (bytes::hasprefix(data, if (le) BOM16LE[..] else BOM16BE[..])) 2z else 0z;
		for (i + 1 < len(data); i += 2) {
			let r = unit(data, i, le);
			if (r >= 0xd800 && r < 0xdc00 && i + 3 < len(data)) {
				const low = unit(data, i + 2, le);
				if (low >= 0xdc00 && low < 0xe000) {
					r = 0x10000 + ((r - 0xd800) << 10) + (low - 0xdc00);
					i += 2;
				};
			};
			if (r >= 0xd800 && r < 0xe000) {
				r = 0xfffd;
			};
			push(&out, r);
		};
	case kind::CP1251, kind::CP1252 =>
		for (let c .. data) {
			push(&out, single(c, k));
		};
	};
	return out;
};

// The bytes to write for UTF-8 text (caller frees).
export fn encode(text: []u8, k: kind) ([]u8 | unmappable) = {
	let out: []u8 = [];
	switch (k) {
	case kind::UTF8 =>
		append(out, text...)!;
		return out;
	case kind::UTF8_BOM =>
		append(out, BOM8...)!;
		append(out, text...)!;
		return out;
	case kind::UTF16LE => append(out, BOM16LE...)!;
	case kind::UTF16BE => append(out, BOM16BE...)!;
	case kind::CP1251, kind::CP1252 => void;
	};

	for (let i = 0z; i < len(text)) {
		const (r, n) = next(text, i);
		const r = if (n == 0) 0xfffdu32 else r;
		i += if (n == 0) 1z else n;
		if (k == kind::UTF16LE || k == kind::UTF16BE) {
			const le = k == kind::UTF16LE;
			if (r >= 0x10000) {
				put(&out, 0xd800 + ((r - 0x10000) >> 10), le);
				put(&out, 0xdc00 + ((r - 0x10000) & 0x3ff), le);
			} else {
				put(&out, r, le);
			};
		} else {
			match (byte_for(r, k)) {
			case let c: u8 => append(out, c)!;
			case void =>
				free(out);
				return r: rune: unmappable;
			};
		};
	};
	return out;
};

fn unit(s: []u8, i: size, le: bool) u32 = {
	const a = s[i]: u32, b = s[i + 1]: u32;
	return if (le) a | b << 8 else a << 8 | b;
};

fn put(out: *[]u8, u: u32, le: bool) void = {
	const lo = (u & 0xff): u8, hi = (u >> 8): u8;
	append(out, if (le) lo else hi)!;
	append(out, if (le) hi else lo)!;
};

fn single(c: u8, k: kind) u32 = {
	if (c < 0x80) {
		return c: u32;
	};
	if (k == kind::CP1251) {
		return if (c >= 0xc0) 0x410 + (c - 0xc0): u32 else cp1251[c - 0x80]: u32;
	};
	return if (c >= 0xa0) c: u32 else cp1252[c - 0x80]: u32;
};

fn byte_for(r: u32, k: kind) (u8 | void) = {
	if (r < 0x80) {
		return r: u8;
	};
	for (let c = 0x80u; c <= 0xff; c += 1) {
		if (single(c: u8, k) == r) {
			return c: u8;
		};
	};
};

// The character at i and its length, or length 0 when the bytes are not UTF-8.
fn next(s: []u8, i: size) (u32, size) = {
	const c = s[i];
	if (c < 0x80) {
		return (c: u32, 1);
	};
	let n = 0z, r = 0u32, min = 0u32;
	if (c & 0xe0 == 0xc0) {
		n = 2;
		r = (c & 0x1f): u32;
		min = 0x80;
	} else if (c & 0xf0 == 0xe0) {
		n = 3;
		r = (c & 0x0f): u32;
		min = 0x800;
	} else if (c & 0xf8 == 0xf0) {
		n = 4;
		r = (c & 0x07): u32;
		min = 0x10000;
	} else {
		return (0, 0);
	};
	if (i + n > len(s)) {
		return (0, 0);
	};
	for (let j = 1z; j < n; j += 1) {
		if (s[i + j] & 0xc0 != 0x80) {
			return (0, 0);
		};
		r = r << 6 | (s[i + j] & 0x3f): u32;
	};
	if (r < min || r > 0x10ffff || (r >= 0xd800 && r < 0xe000)) {
		return (0, 0);
	};
	return (r, n);
};

fn push(out: *[]u8, r: u32) void = {
	if (r < 0x80) {
		append(out, r: u8)!;
	} else if (r < 0x800) {
		append(out, (0xc0 | r >> 6): u8)!;
		append(out, (0x80 | r & 0x3f): u8)!;
	} else if (r < 0x10000) {
		append(out, (0xe0 | r >> 12): u8)!;
		append(out, (0x80 | (r >> 6) & 0x3f): u8)!;
		append(out, (0x80 | r & 0x3f): u8)!;
	} else {
		append(out, (0xf0 | r >> 18): u8)!;
		append(out, (0x80 | (r >> 12) & 0x3f): u8)!;
		append(out, (0x80 | (r >> 6) & 0x3f): u8)!;
		append(out, (0x80 | r & 0x3f): u8)!;
	};
};
