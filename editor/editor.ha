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
