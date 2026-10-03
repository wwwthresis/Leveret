use editor;
use fmt;
use os;
use strings;
use types::c;

// Hare string -> NUL-terminated bytes, as C expects. Release with free.
fn cstr(s: str) []u8 = {
	let out: []u8 = [];
	append(out, strings::toutf8(s)...)!;
	append(out, 0u8)!;
	return out;
};

// Window title: file name, unsaved-changes marker and a warning when trying to close the window
// with unsaved changes.
fn set_title(win: *opaque, path: str, modified: bool, warn: bool) void = {
	let name = path;
	if (name == "") {
		name = "[untitled]";
	};
	let mark = "";
	if (modified) {
		mark = "• ";
	};
	let prefix = "";
	if (warn) {
		prefix = "Unsaved changes! Close the window again to quit. ";
	};
	const s = fmt::asprintf("{}{}{} — Leveret", prefix, mark, name)!;
	defer free(s);
	const ct = cstr(s);
	defer free(ct);
	sdl_set_window_title(win, &ct[0]: *const c::char);
};

fn is_letter(key: u32, lower: u32) bool = key == lower || key == lower - 0x20;

// Copies the selection to the clipboard.
fn copy_selection(ed: *editor::editor) void = {
	if (!editor::has_selection(ed)) {
		return;
	};
	let text = editor::selected_text(ed);
	append(text, 0u8)!;
	defer free(text);
	sdl_set_clipboard_text(&text[0]: *const c::char);
};

// Pastes text from the clipboard at the cursor.
fn paste(ed: *editor::editor) void = {
	match (sdl_get_clipboard_text()) {
	case let p: *[*]u8 =>
		let n = 0z;
		for (p[n] != 0) {
			n += 1;
		};
		editor::insert_text(ed, p[0..n]);
		sdl_free(p: *opaque);
	case null => void;
	};
};

// Key bindings without Ctrl for editor commands.
fn apply_key(ed: *editor::editor, key: u32, shift: bool, page: size) bool = {
	if (key == SDLK_BACKSPACE) {
		editor::backspace(ed);
	} else if (key == SDLK_DELETE) {
		editor::delete_next(ed);
	} else if (key == SDLK_RETURN) {
		editor::insert_newline(ed);
	} else if (key == SDLK_TAB) {
		editor::insert_text(ed, strings::toutf8("    "));
	} else if (key == SDLK_ESCAPE) {
		editor::collapse(ed);
	} else if (key == SDLK_LEFT) {
		editor::move_left(ed, shift);
	} else if (key == SDLK_RIGHT) {
		editor::move_right(ed, shift);
	} else if (key == SDLK_UP) {
		editor::move_up(ed, 1, shift);
	} else if (key == SDLK_DOWN) {
		editor::move_down(ed, 1, shift);
	} else if (key == SDLK_PAGEUP) {
		editor::move_up(ed, page, shift);
	} else if (key == SDLK_PAGEDOWN) {
		editor::move_down(ed, page, shift);
	} else if (key == SDLK_HOME) {
		editor::move_home(ed, shift);
	} else if (key == SDLK_END) {
		editor::move_end(ed, shift);
	} else {
		return false;
	};
	return true;
};
