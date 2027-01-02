// The encoding of the open file: shown in the status bar, changed from there.

use buffer;
use charset;
use editor;
use fmt;
use strings;

def SAVE_KINDS: size = 6;

// what "Reopen as" offers after the six "Save as" lines
const REOPEN_KINDS: [_]charset::kind = [charset::kind::UTF8, charset::kind::CP1251, charset::kind::CP1252];

fn single_byte(k: charset::kind) bool = k == charset::kind::CP1251 || k == charset::kind::CP1252;

// Reads data that should be in `like`'s family. Detection cannot always tell the two
// single-byte pages apart, so a choice already made wins.
fn kind_for(data: []u8, like: charset::kind) charset::kind = {
	const k = charset::detect(data);
	return if (single_byte(k) && single_byte(like)) like else k;
};

// The text of a blob as the editor would show it; takes ownership of data.
fn decoded(data: []u8, like: charset::kind) []u8 = {
	defer free(data);
	return charset::decode(data, kind_for(data, like));
};

// The first character the file's encoding cannot hold.
fn unsavable(ed: *editor::editor) (rune | void) = {
	const text = buffer::to_bytes(&ed.buf);
	defer free(text);
	match (charset::encode(text, ed.enc)) {
	case let data: []u8 =>
		free(data);
		return;
	case let r: charset::unmappable =>
		return r: rune;
	};
};

fn charset_ask(a: *app) void = {
	const d = cur(a);
	if (d.pic != null) {
		return;
	};
	// the dialog owns the list and frees it
	let items: []str = [];
	for (let i = 0z; i < SAVE_KINDS; i += 1) {
		const k = i: u8: charset::kind;
		append(items, strings::concat("Save as ", charset::name(k))!)!;
	};
	for (let k .. REOPEN_KINDS) {
		append(items, strings::concat("Reopen as ", charset::name(k))!)!;
	};
	ui_open_list(&a.u, action::CHARSET, "Encoding", "Saving as converts the file.", items);
};

fn charset_pick(a: *app, at: size) void = {
	ui_close_prompt(&a.u);
	const d = cur(a);
	if (d.pic != null) {
		return;
	};
	if (at < SAVE_KINDS) {
		const k = at: u8: charset::kind;
		if (k == d.ed.enc) {
			return;
		};
		editor::set_encoding(&d.ed, k);
		const msg = fmt::asprintf("Will be saved as {}: press Ctrl+S", charset::name(k))!;
		defer free(msg);
		say(a, msg);
	} else if (at - SAVE_KINDS < len(REOPEN_KINDS)) {
		reopen_as(a, REOPEN_KINDS[at - SAVE_KINDS]);
	};
};

fn reopen_as(a: *app, k: charset::kind) void = {
	const d = cur(a);
	if (len(d.path) == 0 || d.ed.modified) {
		say(a, "Save or undo your changes first");
		return;
	};
	const data = match (read_file(d.path)) {
	case let b: []u8 => yield b;
	case void =>
		say(a, "Could not read the file");
		return;
	};
	defer free(data);
	if (!charset::lossless(data, k)) {
		say(a, "Reading it that way would lose bytes");
		return;
	};
	// a fresh editor: undo must not bring back text read the other way
	lsp_closed(a, d.path);
	git_closed(a, d.path);
	const at = d.ed.cur;
	editor::finish(&d.ed);
	d.ed = editor_from(data, k);
	editor::set_cursor(&d.ed, at, false);
	view_reset(&a.v);
	view_invalidate(&a.v2);
	d.disk = stamp_of(d.path);
};
