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