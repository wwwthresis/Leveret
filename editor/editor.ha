// editor: cursor, selection, edit history and editing commands on top of buffer.

use charset;
use buffer;
use bytes;
use strings;

// Undo depth.
def MAX_UNDO: size = 1000;

// One reversible edit: at position at, removed was taken out and inserted was put in.
export type edit = struct {
	at: size,
	removed: []u8,
	inserted: []u8,
	// Where the cursor was before the edit and where it ended up after.
	cur_before: size,
	cur_after: size,
};

// Description of the last edit.
export type change = struct {
	// Grows with every edit (including undo/redo); 0 means no edits yet.
	serial: u64,
	// Edit position in bytes.
	at: size,
	// What was removed (memory is owned by the editor, overwritten).
	removed: []u8,
	// How many bytes were inserted at the same place.
	inserted_n: size,
	// How many newlines were in the removed and in the inserted text.
	removed_lines: size,
	inserted_lines: size,
};

export type editor = struct {
	buf: buffer::buffer,
	// Cursor position in bytes, always on a UTF-8 character boundary.
	cur: size,
	// The other end of the selection. There is no selection when anchor == cur.
	anchor: size,
	// Desired column (in characters) for up/down movement: on a short
	// line the cursor clamps to the end, but the column is remembered.
	want_col: size,
	// There are unsaved changes.
	modified: bool,
	// Length of undo_stack when the text was last saved, or -1 once that state is unreachable.
	saved: int,
	// New lines are inserted as \r\n.
	crlf: bool,
	// What the file is written back as; the buffer itself is always UTF-8.
	enc: charset::kind,
	// Indent unit found in the file; empty when it gave no clear answer.
	indent: str,
	undo_stack: []edit,
	redo_stack: []edit,
	last: change,
};

// Creates an editor over a buffer (the editor takes ownership of the buffer).
export fn new(buf: buffer::buffer) editor = editor {
	buf = buf,
	cur = 0,
	anchor = 0,
	want_col = 0,
	modified = false,
	saved = 0,
	crlf = false,
	enc = charset::kind::UTF8,
	indent = "",
	undo_stack = [],
	redo_stack = [],
	last = change {
		serial = 0,
		at = 0,
		removed = [],
		inserted_n = 0,
		removed_lines = 0,
		inserted_lines = 0,
	},
};

export fn finish(e: *editor) void = {
	free_edits(e.undo_stack);
	free_edits(e.redo_stack);
	free(e.undo_stack);
	free(e.redo_stack);
	free(e.last.removed);
	buffer::finish(&e.buf);
};

fn free_edits(list: []edit) void = {
	for (let i = 0z; i < len(list); i += 1) {
		free(list[i].removed);
		free(list[i].inserted);
	};
};

// Column (in characters) of position off within its line.
fn column_of(b: *buffer::buffer, off: size) size = {
	const line = buffer::line_of(b, off);
	let p = buffer::line_start(b, line);
	let col = 0z;
	for (p < off) {
		p = buffer::next_cluster(b, p);
		col += 1;
	};
	return col;
};

// Position in line line at column col (or the end of the line, if it is shorter).
fn offset_at(b: *buffer::buffer, line: size, col: size) size = {
	const end = buffer::line_end(b, line);
	let p = buffer::line_start(b, line);
	let c = 0z;
	for (p < end && c < col) {
		p = buffer::next_cluster(b, p);
		c += 1;
	};
	return p;
};

fn sync_col(e: *editor) void = {
	e.want_col = column_of(&e.buf, e.cur);
};

// ---- selection ----

export fn has_selection(e: *editor) bool = e.anchor != e.cur;

export fn selection(e: *editor) (size, size) = {
	if (e.anchor < e.cur) {
		return (e.anchor, e.cur);
	};
	return (e.cur, e.anchor);
};

// Selected text as a new slice (it must be freed with free).
export fn selected_text(e: *editor) []u8 = {
	const (lo, hi) = selection(e);
	let out: []u8 = [];
	buffer::slice_into(&e.buf, lo, hi, &out);
	return out;
};

export fn select_all(e: *editor) void = {
	e.anchor = 0;
	e.cur = e.buf.length;
	sync_col(e);
};

export fn collapse(e: *editor) void = {
	e.anchor = e.cur;
};

// ---- history ----

fn is_newline(s: []u8) bool = len(s) == 1 && s[0] == 10;

// Tries to merge edit rec into the previous one (last), so that typing a word or a series of
// Backspaces is undone in one step.
fn try_merge(last: *edit, rec: edit) bool = {
	// Consecutive typing: an insertion right after the previous insertion.
	if (len(last.removed) == 0 && len(rec.removed) == 0
			&& len(rec.inserted) > 0 && len(rec.inserted) <= 4
			&& !is_newline(rec.inserted) && !is_newline(last.inserted)
			&& rec.at == last.at + len(last.inserted)
			&& len(last.inserted) < 256) {
		append(last.inserted, rec.inserted...)!;
		last.cur_after = rec.cur_after;
		return true;
	};

	// A series of single-character deletions.
	if (len(last.inserted) == 0 && len(rec.inserted) == 0
			&& len(last.removed) > 0 && len(last.removed) < 256
			&& len(rec.removed) > 0 && len(rec.removed) <= 4) {
		if (rec.at + len(rec.removed) == last.at) {
			// Backspace: the new piece lies to the left of the previous one.
			let merged: []u8 = [];
			append(merged, rec.removed...)!;
			append(merged, last.removed...)!;
			free(last.removed);
			last.removed = merged;
			last.at = rec.at;
			last.cur_after = rec.cur_after;
			return true;
		};
		if (rec.at == last.at) {
			// Delete: the next character took the same place.
			append(last.removed, rec.removed...)!;
			last.cur_after = rec.cur_after;
			return true;
		};
	};
	return false;
};

fn count_newlines(s: []u8) size = {
	let n = 0z;
	for (let i = 0z; i < len(s); i += 1) {
		if (s[i] == 10) {
			n += 1;
		};
	};
	return n;
};

// Stores the edit description for the display layer.
fn note_change(e: *editor, at: size, removed: []u8, inserted: []u8) void = {
	e.last.serial += 1;
	e.last.at = at;
	delete(e.last.removed[..]);
	append(e.last.removed, removed...)!;
	e.last.inserted_n = len(inserted);
	e.last.removed_lines = count_newlines(removed);
	e.last.inserted_lines = count_newlines(inserted);
};

fn clear_redo(e: *editor) void = {
	// The saved text can only be in the redo stack if we undid past it.
	if (e.saved > len(e.undo_stack): int) {
		e.saved = -1;
	};
	free_edits(e.redo_stack);
	delete(e.redo_stack[..]);
};

fn sync_modified(e: *editor) void = {
	e.modified = e.saved < 0 || e.saved != len(e.undo_stack): int;
};

// Call after the text was written to disk.
export fn mark_saved(e: *editor) void = {
	e.saved = len(e.undo_stack): int;
	e.modified = false;
};

// The same text will be other bytes on disk, so it counts as unsaved.
export fn set_encoding(e: *editor, k: charset::kind) void = {
	e.enc = k;
	e.saved = -1;
	e.modified = true;
};

// Puts the edit into the history (possibly merging).
fn record(e: *editor, rec: edit) void = {
	clear_redo(e);
	if (len(rec.removed) == 0 && len(rec.inserted) == 0) {
		free(rec.removed);
		free(rec.inserted);
		return;
	};
	// Don't merge into the record that ends in the saved state.
	if (len(e.undo_stack) > 0 && e.saved != len(e.undo_stack): int) {
		let last = &e.undo_stack[len(e.undo_stack) - 1];
		if (try_merge(last, rec)) {
			free(rec.removed);
			free(rec.inserted);
			return;
		};
	};
	append(e.undo_stack, rec)!;
	if (len(e.undo_stack) > MAX_UNDO) {
		free(e.undo_stack[0].removed);
		free(e.undo_stack[0].inserted);
		delete(e.undo_stack[0]);
		e.saved -= 1;
		if (e.saved < 0) {
			e.saved = -1;
		};
	};
};

// Replaces n bytes from position at with ins, records the edit in the history and puts the cursor
// at the end of the inserted text.
fn replace(e: *editor, at: size, n: size, ins: []u8) void = {
	const before = e.cur;
	let removed: []u8 = [];
	buffer::slice_into(&e.buf, at, at + n, &removed);
	buffer::remove_bytes(&e.buf, at, n);
	buffer::insert_bytes(&e.buf, at, ins);
	let inserted: []u8 = [];
	append(inserted, ins...)!;

	e.cur = at + len(ins);
	e.anchor = e.cur;
	sync_col(e);
	note_change(e, at, removed, inserted);
	record(e, edit {
		at = at,
		removed = removed,
		inserted = inserted,
		cur_before = before,
		cur_after = e.cur,
	});
	sync_modified(e);
};

// Undoes the last edit.
export fn undo(e: *editor) void = {
	if (len(e.undo_stack) == 0) {
		return;
	};
	const last = len(e.undo_stack) - 1;
	const rec = e.undo_stack[last];
	delete(e.undo_stack[last]);
	buffer::remove_bytes(&e.buf, rec.at, len(rec.inserted));
	buffer::insert_bytes(&e.buf, rec.at, rec.removed);
	e.cur = rec.cur_before;
	e.anchor = e.cur;
	sync_col(e);
	note_change(e, rec.at, rec.inserted, rec.removed);
	append(e.redo_stack, rec)!;
	sync_modified(e);
};

// Returns the undone edit.
export fn redo(e: *editor) void = {
	if (len(e.redo_stack) == 0) {
		return;
	};
	const last = len(e.redo_stack) - 1;
	const rec = e.redo_stack[last];
	delete(e.redo_stack[last]);
	buffer::remove_bytes(&e.buf, rec.at, len(rec.removed));
	buffer::insert_bytes(&e.buf, rec.at, rec.inserted);
	e.cur = rec.cur_after;
	e.anchor = e.cur;
	sync_col(e);
	note_change(e, rec.at, rec.removed, rec.inserted);
	append(e.undo_stack, rec)!;
	sync_modified(e);
};

// ---- editing ----

export fn insert_text(e: *editor, text: []u8) void = {
	if (len(text) == 0) {
		return;
	};
	const (lo, hi) = selection(e);
	replace(e, lo, hi - lo, text);
};

const LF: [1]u8 = [10];
const CRLF: [2]u8 = [13, 10];

// The line break this document uses.
export fn eol(e: *editor) []u8 = if (e.crlf) CRLF[..] else LF[..];

const SPACES: [_]str = ["", " ", "  ", "   ", "    ", "     ", "      ", "       ", "        "];

// Guesses the indent unit from the first lines of a file: a tab, N spaces, or "" when unsure.
export fn detect_indent(data: []u8) str = {
	let tabs = 0z;
	let deltas: [9]size = [0...];
	let prev = 0z;
	let lines = 0z;
	let i = 0z;
	for (i < len(data) && lines < 300) {
		let end = i;
		for (end < len(data) && data[end] != 10) {
			end += 1;
		};
		lines += 1;
		let w = i;
		for (w < end && data[w] == 32) {
			w += 1;
		};
		const spaces = w - i;
		const blank = w >= end || data[w] == 13;
		// " * text" inside block comments says nothing about indentation
		const comment = spaces == 1 && data[w] == '*';
		if (blank || comment) {
			i = end + 1;
			continue;
		};
		if (w == i && data[i] == 9) {
			tabs += 1;
			prev = 0;
		} else {
			const d = if (spaces > prev) spaces - prev else prev - spaces;
			if (d >= 2 && d <= 8) {
				deltas[d] += 1;
			};
			prev = spaces;
		};
		i = end + 1;
	};
	let best = 0z;
	let n = 0z;
	for (let d = 2z; d <= 8; d += 1) {
		if (deltas[d] > n) {
			best = d;
			n = deltas[d];
		};
	};
	if (tabs >= 2 && tabs > n) {
		return "\t";
	};
	if (n >= 2) {
		return SPACES[best];
	};
	return "";
};

// True if most of the line breaks in data are \r\n.
export fn looks_crlf(data: []u8) bool = {
	let crlf = 0z;
	let lf = 0z;
	for (let i = 0z; i < len(data); i += 1) {
		if (data[i] == 10) {
			if (i > 0 && data[i - 1] == 13) {
				crlf += 1;
			} else {
				lf += 1;
			};
		};
	};
	return crlf > lf;
};

// Copy of text with every line break (\n, \r\n or a lone \r) replaced by the document's own.
export fn normalize_eol(e: *editor, text: []u8) []u8 = {
	const nl = eol(e);
	let out: []u8 = [];
	let i = 0z;
	for (i < len(text)) {
		const c = text[i];
		i += 1;
		if (c == 13) {
			if (i < len(text) && text[i] == 10) {
				i += 1;
			};
			append(out, nl...)!;
		} else if (c == 10) {
			append(out, nl...)!;
		} else {
			append(out, c)!;
		};
	};
	return out;
};

export fn insert_newline(e: *editor) void = {
	insert_text(e, eol(e));
};

// Deletes the selected text (if there is any).
export fn delete_selection(e: *editor) void = {
	if (!has_selection(e)) {
		return;
	};
	let none: []u8 = [];
	const (lo, hi) = selection(e);
	replace(e, lo, hi - lo, none);
};

// Backspace: erases the selection or the character left of the cursor.
export fn backspace(e: *editor) void = {
	if (has_selection(e)) {
		delete_selection(e);
		return;
	};
	if (e.cur == 0) {
		return;
	};
	let none: []u8 = [];
	const prev = buffer::prev_cluster(&e.buf, e.cur);
	replace(e, prev, e.cur - prev, none);
};

// Delete: erases the selection or the character right of the cursor.
export fn delete_next(e: *editor) void = {
	if (has_selection(e)) {
		delete_selection(e);
		return;
	};
	if (e.cur >= e.buf.length) {
		return;
	};
	let none: []u8 = [];
	const next = buffer::next_cluster(&e.buf, e.cur);
	replace(e, e.cur, next - e.cur, none);
};

// ---- movement ----
//
// extend == true extends the selection (Shift), otherwise the selection is cleared.

fn settle(e: *editor, extend: bool) void = {
	if (!extend) {
		e.anchor = e.cur;
	};
};

export fn move_left(e: *editor, extend: bool) void = {
	if (!extend && has_selection(e)) {
		// An arrow key with a selection jumps to its start.
		const (lo, _) = selection(e);
		e.cur = lo;
		e.anchor = lo;
		sync_col(e);
		return;
	};
	e.cur = buffer::prev_cluster(&e.buf, e.cur);
	sync_col(e);
	settle(e, extend);
};

export fn move_right(e: *editor, extend: bool) void = {
	if (!extend && has_selection(e)) {
		// An arrow key with a selection jumps to its end.
		const (_, hi) = selection(e);
		e.cur = hi;
		e.anchor = hi;
		sync_col(e);
		return;
	};
	e.cur = buffer::next_cluster(&e.buf, e.cur);
	sync_col(e);
	settle(e, extend);
};

// Up by n lines, the column is remembered.
export fn move_up(e: *editor, n: size, extend: bool) void = {
	const line = buffer::line_of(&e.buf, e.cur);
	if (line == 0) {
		e.cur = 0;
		e.want_col = 0;
		settle(e, extend);
		return;
	};
	let target = 0z;
	if (n < line) {
		target = line - n;
	};
	e.cur = offset_at(&e.buf, target, e.want_col);
	settle(e, extend);
};

// Down by n lines, the column is remembered.
export fn move_down(e: *editor, n: size, extend: bool) void = {
	const line = buffer::line_of(&e.buf, e.cur);
	const last = buffer::line_count(&e.buf) - 1;
	if (line == last) {
		e.cur = e.buf.length;
		sync_col(e);
		settle(e, extend);
		return;
	};
	let target = last;
	if (n < last - line) {
		target = line + n;
	};
	e.cur = offset_at(&e.buf, target, e.want_col);
	settle(e, extend);
};

export fn move_home(e: *editor, extend: bool) void = {
	const line = buffer::line_of(&e.buf, e.cur);
	e.cur = buffer::line_start(&e.buf, line);
	e.want_col = 0;
	settle(e, extend);
};

export fn move_end(e: *editor, extend: bool) void = {
	const line = buffer::line_of(&e.buf, e.cur);
	e.cur = buffer::line_end(&e.buf, line);
	sync_col(e);
	settle(e, extend);
};

// ---- mouse and search helpers ----

// Puts the cursor at pos (clamped to the text). extend keeps the selection anchor.
export fn set_cursor(e: *editor, pos: size, extend: bool) void = {
	let p = pos;
	if (p > e.buf.length) {
		p = e.buf.length;
	};
	e.cur = snap(&e.buf, p);
	settle(e, extend);
	sync_col(e);
};

// Moves an offset back to the start of the character it points into.
fn snap(b: *buffer::buffer, p: size) size = {
	let q = p;
	for (q > 0 && q < b.length && (buffer::byte_at(b, q) & 0xc0) == 0x80) {
		q -= 1;
	};
	return q;
};

// Selects [from, to): the cursor ends up at `to`.
export fn set_selection(e: *editor, from: size, to: size) void = {
	set_cursor(e, to, false);
	let a = from;
	if (a > e.buf.length) {
		a = e.buf.length;
	};
	e.anchor = snap(&e.buf, a);
};

fn is_word_byte(c: u8) bool = {
	return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
		|| c == 95 || c >= 0x80;
};

// Selects the word around pos (double click).
export fn select_word(e: *editor, pos: size) void = {
	const b = &e.buf;
	let p = pos;
	if (p > b.length) {
		p = b.length;
	};
	let lo = p;
	let hi = p;
	for (lo > 0 && is_word_byte(buffer::byte_at(b, lo - 1))) {
		lo -= 1;
	};
	for (hi < b.length && is_word_byte(buffer::byte_at(b, hi))) {
		hi += 1;
	};
	if (lo == hi && hi < b.length && buffer::byte_at(b, hi) != 10) {
		hi = buffer::next_cluster(b, hi);
	};
	set_selection(e, lo, hi);
};

// Selects the whole line with pos, including its newline (triple click).
export fn select_line(e: *editor, pos: size) void = {
	const b = &e.buf;
	const line = buffer::line_of(b, if (pos > b.length) b.length else pos);
	let hi = buffer::line_end(b, line);
	if (hi < b.length) {
		hi += 1;
	};
	set_selection(e, buffer::line_start(b, line), hi);
};

// ---- tests: hare test editor ----

fn with_text(text: str) editor = {
	let data: []u8 = [];
	append(data, strings::toutf8(text)...)!;
	return new(buffer::from_bytes(data));
};

fn content_is(e: *editor, want: str) bool = {
	const got = buffer::to_bytes(&e.buf);
	defer free(got);
	return bytes::equal(got, strings::toutf8(want));
};

@test fn sticky_column() void = {
	let e = with_text("abcdef\nab\nabcdef");
	defer finish(&e);
	e.cur = 5;
	e.want_col = 5;
	move_down(&e, 1, false);
	assert(e.cur == 9);
	move_down(&e, 1, false);
	assert(e.cur == 15);
	move_up(&e, 2, false);
	assert(e.cur == 5);
};

@test fn characters_are_deleted_whole() void = {
	// an accented letter and a flag
	let e = with_text("e\u0301\U0001f1f7\U0001f1fa");
	defer finish(&e);
	move_end(&e, false);
	backspace(&e);
	assert(e.cur == 3 && e.buf.length == 3);
	move_home(&e, false);
	delete_next(&e);
	assert(e.buf.length == 0);
};

@test fn edges() void = {
	let e = with_text("ab\ncd");
	defer finish(&e);
	move_up(&e, 1, false);
	assert(e.cur == 0);
	e.cur = 4;
	move_down(&e, 1, false);
	assert(e.cur == 5);
	move_home(&e, false);
	assert(e.cur == 3);
	move_end(&e, false);
	assert(e.cur == 5);
};

@test fn typing_and_newline() void = {
	let e = new(buffer::new());
	defer finish(&e);
	insert_text(&e, strings::toutf8("ab"));
	insert_newline(&e);
	insert_text(&e, strings::toutf8("c"));
	assert(content_is(&e, "ab\nc"));
	assert(e.cur == 4);
	assert(buffer::line_count(&e.buf) == 2);
	backspace(&e);
	backspace(&e);
	assert(content_is(&e, "ab"));
	move_left(&e, false);
	delete_next(&e);
	assert(content_is(&e, "a"));
	assert(e.modified);
};

@test fn undo_to_saved_state_is_clean() void = {
	let e = new(buffer::new());
	defer finish(&e);
	insert_text(&e, strings::toutf8("ab"));
	mark_saved(&e);
	assert(!e.modified);
	insert_text(&e, strings::toutf8("c"));
	assert(e.modified);
	undo(&e);
	assert(!e.modified);
	redo(&e);
	assert(e.modified);
};

@test fn typing_after_save_does_not_swallow_the_saved_state() void = {
	let e = new(buffer::new());
	defer finish(&e);
	insert_text(&e, strings::toutf8("a"));
	mark_saved(&e);
	// Same kind of edit as before: it must not merge into the saved one.
	insert_text(&e, strings::toutf8("b"));
	undo(&e);
	assert(!e.modified);
	assert(content_is(&e, "a"));
};

@test fn editing_after_undoing_past_the_save() void = {
	let e = new(buffer::new());
	defer finish(&e);
	insert_text(&e, strings::toutf8("a"));
	mark_saved(&e);
	undo(&e);
	assert(e.modified);
	insert_text(&e, strings::toutf8("z"));
	undo(&e);
	// The saved text is gone for good, so the buffer is never clean again.
	assert(e.modified);
};

@test fn backspace_utf8() void = {
	let e = with_text("αβ");
	defer finish(&e);
	e.cur = e.buf.length;
	e.anchor = e.cur;
	backspace(&e);
	assert(e.cur == 2);
	assert(content_is(&e, "α"));
};

@test fn selection_basics() void = {
	let e = with_text("abc");
	defer finish(&e);
	move_right(&e, true);
	move_right(&e, true);
	assert(has_selection(&e));
	const sel = selected_text(&e);
	defer free(sel);
	assert(bytes::equal(sel, strings::toutf8("ab")));
	// An arrow key without Shift jumps to the start of the selection and clears it.
	move_left(&e, false);
	assert(e.cur == 0);
	assert(!has_selection(&e));
	select_all(&e);
	assert(e.anchor == 0 && e.cur == 3);
};

@test fn typing_replaces_selection() void = {
	let e = with_text("hello world");
	defer finish(&e);
	e.anchor = 0;
	e.cur = 5;
	insert_text(&e, strings::toutf8("HI"));
	assert(content_is(&e, "HI world"));
	assert(e.cur == 2);
	assert(!has_selection(&e));
	e.anchor = 3;
	e.cur = 8;
	backspace(&e);
	assert(content_is(&e, "HI "));
};

@test fn undo_redo_typing() void = {
	let e = new(buffer::new());
	defer finish(&e);
	insert_text(&e, strings::toutf8("a"));
	insert_text(&e, strings::toutf8("b"));
	insert_newline(&e);
	insert_text(&e, strings::toutf8("c"));
	assert(content_is(&e, "ab\nc"));
	// Typing is merged: "ab", then "\n", then "c".
	undo(&e);
	assert(content_is(&e, "ab\n"));
	undo(&e);
	assert(content_is(&e, "ab"));
	undo(&e);
	assert(content_is(&e, ""));
	assert(e.cur == 0);
	redo(&e);
	assert(content_is(&e, "ab"));
	redo(&e);
	assert(content_is(&e, "ab\n"));
	// A new edit resets redo.
	insert_text(&e, strings::toutf8("x"));
	redo(&e);
	assert(content_is(&e, "ab\nx"));
};

@test fn undo_backspace_run() void = {
	let e = with_text("abc");
	defer finish(&e);
	e.cur = 3;
	e.anchor = 3;
	backspace(&e);
	backspace(&e);
	assert(content_is(&e, "a"));
	undo(&e);
	assert(content_is(&e, "abc"));
	assert(e.cur == 3);
	redo(&e);
	assert(content_is(&e, "a"));
};

@test fn change_tracking() void = {
	let e = with_text("ab\ncd");
	defer finish(&e);
	assert(e.last.serial == 0);
	e.cur = 1;
	e.anchor = 1;
	insert_text(&e, strings::toutf8("xy"));
	assert(e.last.serial == 1);
	assert(e.last.at == 1);
	assert(e.last.inserted_n == 2);
	assert(len(e.last.removed) == 0);
	assert(e.last.inserted_lines == 0 && e.last.removed_lines == 0);
	// Enter: one new line
	insert_newline(&e);
	assert(e.last.serial == 2);
	assert(e.last.inserted_lines == 1);
	// Deleting a newline (Backspace at the start of a line)
	backspace(&e);
	assert(e.last.serial == 3);
	assert(e.last.removed_lines == 1);
	assert(bytes::equal(e.last.removed, strings::toutf8("\n")));
	// Undo is also described as an edit
	undo(&e);
	assert(e.last.serial == 4);
	assert(e.last.inserted_lines == 1);
};

@test fn word_and_line_selection() void = {
	let e = with_text("foo bar_1 baz\nnext");
	defer finish(&e);
	select_word(&e, 5);
	assert(e.anchor == 4 && e.cur == 9);
	select_word(&e, 3); // right after "foo": still the word
	assert(e.anchor == 0 && e.cur == 3);
	select_line(&e, 2);
	assert(e.anchor == 0 && e.cur == 14);
	set_cursor(&e, 999, false);
	assert(e.cur == e.buf.length && e.anchor == e.cur);
	set_selection(&e, 2, 6);
	assert(e.anchor == 2 && e.cur == 6);
	set_cursor(&e, 1, true);
	assert(e.anchor == 2 && e.cur == 1);
};

@test fn crlf_documents_keep_their_line_breaks() void = {
	let e = with_text("a\r\nb");
	defer finish(&e);
	e.crlf = looks_crlf(strings::toutf8("a\r\nb"));
	assert(e.crlf);
	e.cur = e.buf.length;
	e.anchor = e.cur;
	insert_newline(&e);
	insert_text(&e, strings::toutf8("c"));
	assert(content_is(&e, "a\r\nb\r\nc"));
	// Backspace over a line break removes both bytes.
	move_left(&e, false);
	backspace(&e);
	assert(content_is(&e, "a\r\nbc"));
	const mixed = normalize_eol(&e, strings::toutf8("x\ny\r\nz"));
	defer free(mixed);
	assert(bytes::equal(mixed, strings::toutf8("x\r\ny\r\nz")));
};

@test fn indent_detection() void = {
	assert(detect_indent(strings::toutf8("a\n\tb\n\t\tc\n\td\n")) == "\t");
	assert(detect_indent(strings::toutf8("a {\n  b {\n    c;\n  }\n  d;\n}\n")) == "  ");
	assert(detect_indent(strings::toutf8("a {\n    b;\n    c;\n    d;\n}\n")) == "    ");
	assert(detect_indent(strings::toutf8("/*\n * x\n * y\n * z\n */\n")) == "");
	assert(detect_indent(strings::toutf8("one line\n")) == "");
};
