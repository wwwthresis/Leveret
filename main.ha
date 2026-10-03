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

export fn main() void = {
	if (len(os::args) < 2) {
		fmt::fatal("usage: leveret <font.ttf> [file]");
	};
	let path = "";
	if (len(os::args) >= 3) {
		path = os::args[2];
	};

	let ed = match (open_editor(path)) {
	case let e: editor::editor =>
		yield e;
	case void =>
		return; // reason already printed
	};
	defer editor::finish(&ed);

	if (!sdl_init(SDL_INIT_VIDEO) || !ttf_init()) {
		fmt::fatal("could not start SDL or SDL_ttf");
	};

	const title = cstr("Leveret");
	defer free(title);
	const win = sdl_create_window(&title[0]: *const c::char, 1100, 700, SDL_WINDOW_RESIZABLE) as *opaque;
	const ren = sdl_create_renderer(win, null) as *opaque;
	sdl_start_text_input(win);

	const fontpath = cstr(os::args[1]);
	defer free(fontpath);
	const font = ttf_open_font(&fontpath[0]: *const c::char, 22.0) as *opaque;
	const lh = ttf_get_font_line_skip(font): f32;

	let v = view_new();
	let q = queue { raw = [0...] };

	let running = true;
	let quit_armed = false;
	let shown_modified = ed.modified;
	let shown_warn = false;
	let last_input = sdl_get_ticks();
	set_title(win, path, ed.modified, false);

	for (running) {
		// Sleep until an event or until the caret has to blink.
		const since = sdl_get_ticks() - last_input;
		const timeout = (500 - since % 500): i32;

		let ww = 0;
		let wh = 0;
		sdl_get_window_size(win, &ww, &wh);
		const page = visible_rows(wh: f32, lh);

		let ev = wait_event(&q, timeout);
		for (true) {
			match (ev) {
			case let s: signal =>
				if (s == signal::NONE) {
					break;
				};
				if (s == signal::QUIT) {
					if (ed.modified && !quit_armed) {
						// The first close with unsaved changes only warns.
						quit_armed = true;
					} else {
						running = false;
					};
				};
			case let t: text_event =>
				editor::insert_text(&ed, t.text);
				last_input = sdl_get_ticks();
				quit_armed = false;
			case let k: key_event =>
				last_input = sdl_get_ticks();
				quit_armed = false;
				const ctrl = (k.mods & KMOD_CTRL) != 0;
				const shift = (k.mods & KMOD_SHIFT) != 0;
				if (ctrl && is_letter(k.key, SDLK_S)) {
					save(&ed, path);
				} else if (ctrl && is_letter(k.key, SDLK_A)) {
					editor::select_all(&ed);
				} else if (ctrl && is_letter(k.key, SDLK_C)) {
					copy_selection(&ed);
				} else if (ctrl && is_letter(k.key, SDLK_X)) {
					copy_selection(&ed);
					editor::delete_selection(&ed);
				} else if (ctrl && is_letter(k.key, SDLK_V)) {
					paste(&ed);
				} else if (ctrl && is_letter(k.key, SDLK_Z)) {
					if (shift) {
						editor::redo(&ed);
					} else {
						editor::undo(&ed);
					};
				} else if (ctrl && is_letter(k.key, SDLK_Y)) {
					editor::redo(&ed);
				} else {
					apply_key(&ed, k.key, shift, page);
				};
			};
			ev = poll_event(&q);
		};

		if (ed.modified != shown_modified || quit_armed != shown_warn) {
			shown_modified = ed.modified;
			shown_warn = quit_armed;
			set_title(win, path, ed.modified, quit_armed);
		};

		const caret_on = ((sdl_get_ticks() - last_input) / 500) % 2 == 0;
		view_draw(&v, ren, font, &ed, ww: f32, wh: f32, lh, caret_on);
	};

	view_finish(&v);
	ttf_quit();
	sdl_quit();
};
