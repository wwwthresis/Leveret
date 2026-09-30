// editor: cursor, selection, edit history and editing commands on top of buffer.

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
	undo_stack: []edit,
	redo_stack: []edit,
};

// Creates an editor over a buffer (the editor takes ownership of the buffer).
export fn new(buf: buffer::buffer) editor = editor {
	buf = buf,
	cur = 0,
	anchor = 0,
	want_col = 0,
	modified = false,
	undo_stack = [],
	redo_stack = [],
};

export fn finish(e: *editor) void = {
	free_edits(e.undo_stack);
	free_edits(e.redo_stack);
	free(e.undo_stack);
	free(e.redo_stack);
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
		p = buffer::next_char(b, p);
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
		p = buffer::next_char(b, p);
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

fn clear_redo(e: *editor) void = {
	free_edits(e.redo_stack);
	delete(e.redo_stack[..]);
};

// Puts the edit into the history (possibly merging).
fn record(e: *editor, rec: edit) void = {
	clear_redo(e);
	if (len(rec.removed) == 0 && len(rec.inserted) == 0) {
		free(rec.removed);
		free(rec.inserted);
		return;
	};
	if (len(e.undo_stack) > 0) {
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
	e.modified = true;
	sync_col(e);
	record(e, edit {
		at = at,
		removed = removed,
		inserted = inserted,
		cur_before = before,
		cur_after = e.cur,
	});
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
	e.modified = true;
	sync_col(e);
	append(e.redo_stack, rec)!;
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
	e.modified = true;
	sync_col(e);
	append(e.undo_stack, rec)!;
};

// ---- editing ----

export fn insert_text(e: *editor, text: []u8) void = {
	if (len(text) == 0) {
		return;
	};
	const (lo, hi) = selection(e);
	replace(e, lo, hi - lo, text);
};

export fn insert_newline(e: *editor) void = {
	let nl: [1]u8 = [10];
	insert_text(e, nl[..]);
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
	const prev = buffer::prev_char(&e.buf, e.cur);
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
	const next = buffer::next_char(&e.buf, e.cur);
	replace(e, e.cur, next - e.cur, none);
};
