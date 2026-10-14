// Editing commands that work on whole lines and on bracket pairs: block indent, comment toggle,
// line move/duplicate, smart newline, auto-closing pairs, matching bracket.

use buffer;
use bytes;
use strings;

// How far (in bytes) the matching bracket is searched for.
def BRACKET_WINDOW: size = 20000;

// One change of a text range: at old offset `at`, `rm` bytes are replaced with `ins`.
type tedit = struct {
	at: size,
	rm: size,
	ins: []u8,
};

fn text_of(e: *editor, from: size, to: size) []u8 = {
	let out: []u8 = [];
	buffer::slice_into(&e.buf, from, to, &out);
	return out;
};

fn is_blank_byte(c: u8) bool = c == 32 || c == 9;

fn is_word_char(c: u8) bool = is_word_byte(c);

// Lines touched by the selection: (first, last).
fn block_lines(e: *editor) (size, size) = {
	const (lo, hi) = selection(e);
	const first = buffer::line_of(&e.buf, lo);
	let last = buffer::line_of(&e.buf, hi);
	if (hi > lo && last > first && hi == buffer::line_start(&e.buf, last)) {
		last -= 1;
	};
	return (first, last);
};

// Where an old offset ends up after the edits (sorted, not overlapping) are applied.
fn map_pos(edits: []tedit, p: size) size = {
	let shift = 0i64;
	for (let i = 0z; i < len(edits); i += 1) {
		const ed = edits[i];
		if (ed.rm == 0) {
			if (p > ed.at) {
				shift += len(ed.ins): i64;
			};
		} else if (p >= ed.at + ed.rm) {
			shift += (len(ed.ins): i64) - (ed.rm: i64);
		} else if (p > ed.at) {
			shift += ((ed.at + len(ed.ins)): i64) - (p: i64);
		};
	};
	return ((p: i64) + shift): size;
};

// Applies the edits as ONE history entry and keeps the selection (direction included).
fn apply_edits(e: *editor, edits: []tedit) void = {
	if (len(edits) == 0) {
		return;
	};
	const (lo, hi) = selection(e);
	const forward = e.anchor <= e.cur;
	const first = edits[0].at;
	const last_ed = edits[len(edits) - 1];
	const last = last_ed.at + last_ed.rm;
	const old = text_of(e, first, last);
	defer free(old);
	let out: []u8 = [];
	defer free(out);
	let pos = first;
	for (let i = 0z; i < len(edits); i += 1) {
		const ed = edits[i];
		append(out, old[pos - first..ed.at - first]...)!;
		append(out, ed.ins...)!;
		pos = ed.at + ed.rm;
	};
	const nlo = map_pos(edits, lo);
	const nhi = map_pos(edits, hi);
	replace(e, first, last - first, out);
	if (forward) {
		set_selection(e, nlo, nhi);
	} else {
		set_selection(e, nhi, nlo);
	};
};

// Adds one indent unit at the start of every non-empty line of the selection (or the cursor line).
export fn indent_lines(e: *editor, unit: str) void = {
	const (fl, ll) = block_lines(e);
	const u = strings::toutf8(unit);
	let edits: []tedit = [];
	defer free(edits);
	for (let l = fl; l <= ll; l += 1) {
		const s = buffer::line_start(&e.buf, l);
		if (buffer::line_end(&e.buf, l) == s) {
			continue;
		};
		append(edits, tedit { at = s, rm = 0, ins = u })!;
	};
	apply_edits(e, edits);
};

// Removes one indent unit (a tab or up to unit-width spaces) from the start of every line.
export fn dedent_lines(e: *editor, unit: str) void = {
	const (fl, ll) = block_lines(e);
	let width = len(strings::toutf8(unit));
	if (unit == "\t") {
		width = 4;
	};
	const none: []u8 = [];
	let edits: []tedit = [];
	defer free(edits);
	for (let l = fl; l <= ll; l += 1) {
		const s = buffer::line_start(&e.buf, l);
		const end = buffer::line_end(&e.buf, l);
		if (s == end) {
			continue;
		};
		let n = 0z;
		if (buffer::byte_at(&e.buf, s) == 9) {
			n = 1;
		} else {
			for (n < width && s + n < end && buffer::byte_at(&e.buf, s + n) == 32) {
				n += 1;
			};
		};
		if (n > 0) {
			append(edits, tedit { at = s, rm = n, ins = none })!;
		};
	};
	apply_edits(e, edits);
};

// Comments the lines of the selection out, or back in if all of them are already commented.
// open/close are the markers ("//" and "", or "<!--" and "-->").
export fn toggle_comment(e: *editor, open: str, close: str) bool = {
	if (len(open) == 0) {
		return false;
	};
	const o = strings::toutf8(open);
	const c = strings::toutf8(close);
	const (fl, ll) = block_lines(e);

	let all = true;
	let any = false;
	let min_ind = 0z;
	for (let l = fl; l <= ll; l += 1) {
		const ls = buffer::line_start(&e.buf, l);
		const t = text_of(e, ls, buffer::line_end(&e.buf, l));
		defer free(t);
		let ind = 0z;
		for (ind < len(t) && is_blank_byte(t[ind])) {
			ind += 1;
		};
		if (ind == len(t)) {
			continue;
		};
		if (!any || ind < min_ind) {
			min_ind = ind;
		};
		any = true;
		const rest = t[ind..];
		if (!bytes::hasprefix(rest, o)) {
			all = false;
		} else if (len(c) > 0 && !bytes::hassuffix(rest, c)) {
			all = false;
		};
	};
	if (!any) {
		return true;
	};

	let open_sp: []u8 = [];
	defer free(open_sp);
	append(open_sp, o...)!;
	append(open_sp, 32)!;
	let sp_close: []u8 = [];
	defer free(sp_close);
	append(sp_close, 32)!;
	append(sp_close, c...)!;
	const none: []u8 = [];

	let edits: []tedit = [];
	defer free(edits);
	for (let l = fl; l <= ll; l += 1) {
		const ls = buffer::line_start(&e.buf, l);
		const le = buffer::line_end(&e.buf, l);
		const t = text_of(e, ls, le);
		defer free(t);
		let ind = 0z;
		for (ind < len(t) && is_blank_byte(t[ind])) {
			ind += 1;
		};
		if (ind == len(t)) {
			continue;
		};
		if (all) {
			let rm = len(o);
			if (ind + rm < len(t) && t[ind + rm] == 32) {
				rm += 1;
			};
			append(edits, tedit { at = ls + ind, rm = rm, ins = none })!;
			if (len(c) > 0) {
				let rm2 = len(c);
				if (len(t) - len(c) > ind + rm && t[len(t) - len(c) - 1] == 32) {
					rm2 += 1;
				};
				append(edits, tedit { at = le - rm2, rm = rm2, ins = none })!;
			};
		} else {
			append(edits, tedit { at = ls + min_ind, rm = 0, ins = open_sp })!;
			if (len(c) > 0) {
				append(edits, tedit { at = le, rm = 0, ins = sp_close })!;
			};
		};
	};
	apply_edits(e, edits);
	return true;
};

// Duplicates the cursor line, or the selected text right after itself.
export fn duplicate(e: *editor) void = {
	if (has_selection(e)) {
		const t = selected_text(e);
		defer free(t);
		const (_, hi) = selection(e);
		replace(e, hi, 0, t);
		set_selection(e, hi, hi + len(t));
		return;
	};
	const l = buffer::line_of(&e.buf, e.cur);
	const ls = buffer::line_start(&e.buf, l);
	const le = buffer::line_end(&e.buf, l);
	const col = e.cur - ls;
	let ins: []u8 = [];
	defer free(ins);
	append(ins, 10)!;
	buffer::slice_into(&e.buf, ls, le, &ins);
	replace(e, le, 0, ins);
	set_cursor(e, le + 1 + col, false);
};

// Moves the lines of the selection one line up or down (the selection moves with them).
export fn move_lines(e: *editor, up: bool) void = {
	const (fl, ll) = block_lines(e);
	const (lo, hi) = selection(e);
	const forward = e.anchor <= e.cur;
	const bs = buffer::line_start(&e.buf, fl);
	const be = buffer::line_end(&e.buf, ll);
	const block = text_of(e, bs, be);
	defer free(block);
	let out: []u8 = [];
	defer free(out);
	let from = 0z;
	let to = 0z;
	let nlo = 0z;
	let nhi = 0z;
	if (up) {
		if (fl == 0) {
			return;
		};
		const ps = buffer::line_start(&e.buf, fl - 1);
		const prev = text_of(e, ps, buffer::line_end(&e.buf, fl - 1));
		defer free(prev);
		append(out, block...)!;
		append(out, 10)!;
		append(out, prev...)!;
		from = ps;
		to = be;
		nlo = lo - (len(prev) + 1);
		nhi = hi - (len(prev) + 1);
	} else {
		if (ll + 1 >= buffer::line_count(&e.buf)) {
			return;
		};
		const ne = buffer::line_end(&e.buf, ll + 1);
		const next = text_of(e, buffer::line_start(&e.buf, ll + 1), ne);
		defer free(next);
		append(out, next...)!;
		append(out, 10)!;
		append(out, block...)!;
		from = bs;
		to = ne;
		nlo = lo + len(next) + 1;
		nhi = hi + len(next) + 1;
	};
	replace(e, from, to - from, out);
	if (forward) {
		set_selection(e, nlo, nhi);
	} else {
		set_selection(e, nhi, nlo);
	};
};

// Enter with auto-indent: the new line gets the indent of the current one, one unit more after an
// opening bracket (and after ':' when colon_opens is set, for Python).
export fn newline_indent(e: *editor, unit: str, colon_opens: bool) void = {
	const (lo, hi) = selection(e);
	const ls = buffer::line_start(&e.buf, buffer::line_of(&e.buf, lo));
	const prefix = text_of(e, ls, lo);
	defer free(prefix);
	let ws = 0z;
	for (ws < len(prefix) && is_blank_byte(prefix[ws])) {
		ws += 1;
	};
	let end = len(prefix);
	for (end > ws && is_blank_byte(prefix[end - 1])) {
		end -= 1;
	};
	let last = 0u8;
	if (end > ws) {
		last = prefix[end - 1];
	};
	const opens = last == 123 || last == 40 || last == 91;
	let ins: []u8 = [];
	defer free(ins);
	append(ins, 10)!;
	append(ins, prefix[..ws]...)!;
	if (opens || (colon_opens && last == 58)) {
		append(ins, strings::toutf8(unit)...)!;
	};
	const cursor_off = len(ins);
	if (opens && hi < e.buf.length) {
		const n = buffer::byte_at(&e.buf, hi);
		if ((last == 123 && n == 125) || (last == 40 && n == 41) || (last == 91 && n == 93)) {
			append(ins, 10)!;
			append(ins, prefix[..ws]...)!;
		};
	};
	replace(e, lo, hi - lo, ins);
	set_cursor(e, lo + cursor_off, false);
};

fn closer_of(c: u8, quotes: str) u8 = {
	switch (c) {
	case 40 =>
		return 41;
	case 91 =>
		return 93;
	case 123 =>
		return 125;
	case 34, 39, 96 =>
		if (bytes::contains(strings::toutf8(quotes), c)) {
			return c;
		};
		return 0;
	case =>
		return 0;
	};
};

fn is_closer(c: u8) bool = c == 41 || c == 93 || c == 125;

fn is_quote(c: u8) bool = c == 34 || c == 39 || c == 96;

// Typing a character: wraps a selection in a pair, types over an existing closing character,
// auto-closes brackets and quotes, and moves a closing bracket back one unit on a blank line.
// quotes is the language's list of quote characters (only those are auto-closed).
export fn type_char(e: *editor, text: []u8, unit: str, quotes: str) void = {
	if (len(text) != 1) {
		insert_text(e, text);
		return;
	};
	const c = text[0];
	const (lo, hi) = selection(e);
	const close = closer_of(c, quotes);

	if (hi > lo) {
		if (close != 0) {
			let ins: []u8 = [];
			defer free(ins);
			append(ins, c)!;
			buffer::slice_into(&e.buf, lo, hi, &ins);
			append(ins, close)!;
			replace(e, lo, hi - lo, ins);
			set_selection(e, lo + 1, hi + 1);
			return;
		};
		insert_text(e, text);
		return;
	};

	let next = 0u8;
	if (lo < e.buf.length) {
		next = buffer::byte_at(&e.buf, lo);
	};
	// Type over an already present closing character.
	if ((is_closer(c) || (is_quote(c) && close == c)) && next == c) {
		set_cursor(e, lo + 1, false);
		return;
	};
	// A closing bracket on a line that only has indentation: take one unit back.
	if (is_closer(c)) {
		const ls = buffer::line_start(&e.buf, buffer::line_of(&e.buf, lo));
		const prefix = text_of(e, ls, lo);
		defer free(prefix);
		const u = strings::toutf8(unit);
		let blank = len(prefix) > 0;
		for (let i = 0z; i < len(prefix); i += 1) {
			if (!is_blank_byte(prefix[i])) {
				blank = false;
			};
		};
		if (blank && bytes::hassuffix(prefix, u)) {
			replace(e, lo - len(u), len(u), text);
			return;
		};
		insert_text(e, text);
		return;
	};
	if (close != 0) {
		let prev = 0u8;
		if (lo > 0) {
			prev = buffer::byte_at(&e.buf, lo - 1);
		};
		const room = next == 0 || is_blank_byte(next) || next == 10 || next == 13
			|| is_closer(next) || next == 44 || next == 59;
		let ok = room;
		if (is_quote(c)) {
			ok = room && !is_word_char(prev) && !is_quote(prev) && prev != 92;
		};
		if (ok) {
			let pair: [2]u8 = [c, close];
			replace(e, lo, 0, pair[..]);
			set_cursor(e, lo + 1, false);
			return;
		};
	};
	insert_text(e, text);
};

// Backspace that also removes the closing half of an empty pair: "(|)" -> "|".