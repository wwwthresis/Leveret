// search: plain-text search (no regular expressions) over byte slices.

use bytes;
use strings;

fn lower(c: u8) u8 = {
	if (c >= 65 && c <= 90) {
		return c + 32;
	};
	return c;
};

// Should the search ignore case for this query?
export fn ignore_case(needle: []u8) bool = {
	for (let i = 0z; i < len(needle); i += 1) {
		if (needle[i] >= 65 && needle[i] <= 90) {
			return false;
		};
	};
	return true;
};

// Does needle occur in hay at position at?
export fn matches_at(hay: []u8, at: size, needle: []u8, nocase: bool) bool = {
	if (len(needle) == 0 || at + len(needle) > len(hay)) {
		return false;
	};
	for (let k = 0z; k < len(needle); k += 1) {
		let a = hay[at + k];
		let b = needle[k];
		if (nocase) {
			a = lower(a);
			b = lower(b);
		};
		if (a != b) {
			return false;
		};
	};
	return true;
};

// First match starting at or after `from`.
export fn find_next(hay: []u8, needle: []u8, from: size, nocase: bool) (size | void) = {
	if (len(needle) == 0) {
		return void;
	};
	for (let i = from; i + len(needle) <= len(hay); i += 1) {
		if (matches_at(hay, i, needle, nocase)) {
			return i;
		};
	};
	return void;
};

// Last match starting strictly before `before`.
export fn find_prev(hay: []u8, needle: []u8, before: size, nocase: bool) (size | void) = {
	if (len(needle) == 0 || len(hay) < len(needle)) {
		return void;
	};
	let i = before;
	if (i > len(hay) - len(needle) + 1) {
		i = len(hay) - len(needle) + 1;
	};
	for (i > 0) {
		i -= 1;
		if (matches_at(hay, i, needle, nocase)) {
			return i;
		};
	};
	return void;
};

// Number of non-overlapping matches, and how many of them start before `pos` (so the match at
// `pos` itself is number `before + 1`).
export fn count(hay: []u8, needle: []u8, pos: size, nocase: bool) (size, size) = {
	let total = 0z;
	let before = 0z;
	let i = 0z;
	for (true) {
		match (find_next(hay, needle, i, nocase)) {
		case let m: size =>
			if (m < pos) {
				before += 1;
			};
			total += 1;
			i = m + len(needle);
		case void =>
			break;
		};
	};
	return (total, before);
};

// Copy of hay with every match of needle replaced by repl, and how many were replaced. The result
// must be freed with free.
export fn replace_all(hay: []u8, needle: []u8, repl: []u8, nocase: bool) ([]u8, size) = {
	let out: []u8 = [];
	if (len(needle) == 0) {
		append(out, hay...)!;
		return (out, 0);
	};
	let n = 0z;
	let i = 0z;
	for (true) {
		match (find_next(hay, needle, i, nocase)) {
		case let m: size =>
			append(out, hay[i..m]...)!;
			append(out, repl...)!;
			i = m + len(needle);
			n += 1;
		case void =>
			break;
		};
	};
	append(out, hay[i..]...)!;
	return (out, n);
};

@test fn smart_case() void = {
	assert(ignore_case(['f', 'o', 'o']: []u8));
	assert(!ignore_case(['F', 'o', 'o']: []u8));
};

@test fn forward_and_backward() void = {
	const hay: []u8 = [102, 111, 111, 32, 70, 79, 79, 32, 102, 111, 111]; // "foo FOO foo"
	const q: []u8 = [102, 111, 111];
	assert(find_next(hay, q, 0, true) as size == 0);
	assert(find_next(hay, q, 1, true) as size == 4);
	assert(find_next(hay, q, 5, true) as size == 8);
	assert(find_next(hay, q, 9, true) is void);
	// Exact: "FOO" is skipped.
	assert(find_next(hay, q, 1, false) as size == 8);
	assert(find_prev(hay, q, 8, true) as size == 4);
	assert(find_prev(hay, q, 4, true) as size == 0);
	assert(find_prev(hay, q, 0, true) is void);
	assert(find_prev(hay, q, 100, true) as size == 8);
	const empty: []u8 = [];
	assert(find_next(hay, empty, 0, true) is void);
};

@test fn counting() void = {
	const hay: []u8 = [97, 97, 97, 97, 98, 97, 97]; // "aaaabaa"
	const q: []u8 = [97, 97];
	const (total, before) = count(hay, q, 4, true);
	assert(total == 3); // non-overlapping: 0-2, 2-4, 5-7
	assert(before == 2);
};

@test fn replacing_everything() void = {
	const (r, n) = replace_all(strings::toutf8("a Cat cat"), strings::toutf8("cat"), strings::toutf8("dog"), true);
	defer free(r);
	assert(n == 2);
	assert(bytes::equal(r, strings::toutf8("a dog dog")));
	const (r2, n2) = replace_all(strings::toutf8("aaa"), strings::toutf8("aa"), strings::toutf8("b"), false);
	defer free(r2);
	assert(n2 == 1 && bytes::equal(r2, strings::toutf8("ba")));
	const (r3, n3) = replace_all(strings::toutf8("x"), strings::toutf8(""), strings::toutf8("y"), false);
	defer free(r3);
	assert(n3 == 0 && bytes::equal(r3, strings::toutf8("x")));
};
