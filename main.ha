use buffer;
use editor;
use fmt;
use fs;
use os;
use bytes;
use paths;
use search;
use theme;
use syntax;
use tree;
use strconv;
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
	let name = paths::basename(path);
	if (path == "") {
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

fn open_font(path: str, pt: f32) nullable *opaque = {
	const p = cstr(path);
	defer free(p);
	return ttf_open_font(&p[0]: *const c::char, pt);
};

def FONT_PT: f32 = 22.0;
def ZOOM_STEP: f32 = 2.0;
def ZOOM_MIN: f32 = 10.0;
def ZOOM_MAX: f32 = 64.0;

// One open tab. Path is full or "" (untitled), owned.
type doc = struct {
	ed: editor::editor,
	path: str,
};

// Hare has no closures, so action handlers receive *app.
type app = struct {
	docs: []doc,
	active: size,
	// Tab whose close was already requested once with unsaved changes (or len(docs)).
	close_armed: size,
	// Project root or "".
	root: str,
	// What the dialog is about (rename): the source path. Owned by app.
	target: str,
	th: theme::theme,
	v: view,
	u: ui,
	win: *opaque,
	ren: *opaque,
	font: *opaque,
	// Editor text font (zoomable); the interface keeps `font`.
	efont: *opaque,
	ed_pt: f32,
	fontpath: str,
	scale: f32,
	running: bool,
	quit_armed: bool,
	last_input: u64,
	// Editor canvas of the last frame (for mouse hit-testing).
	ecv: canvas,
	dragging_text: bool,
	cursors: [12]nullable *opaque,
	cursor_kind: u32,
	// What the match counter was computed for.
	fs_serial: u64,
	fs_cur: size,
	fs_anchor: size,
	fs_sig: size,
};

fn set_str(dst: *str, value: str) void = {
	if (len(*dst) > 0) {
		free(*dst);
	};
	*dst = strings::dup(value)!;
};

fn set_path(a: *app, p: str) void = {
	set_str(&cur(a).path, p);
	a.u.file_path = cur(a).path;
	view_set_lang(&a.v, cur(a).path);
};

fn say(a: *app, msg: str) void = ui_toast(&a.u, msg);

fn say_error(a: *app, what: str, err: fs::error) void = {
	const m = fmt::asprintf("{}: {}", what, fs::strerror(err))!;
	defer free(m);
	say(a, m);
};

// Sets the editor text size (logical points) and keeps the scroll position stable.
fn zoom_to(a: *app, pt: f32) void = {
	let p = pt;
	if (p < ZOOM_MIN) {
		p = ZOOM_MIN;
	};
	if (p > ZOOM_MAX) {
		p = ZOOM_MAX;
	};
	if (p == a.ed_pt) {
		return;
	};
	match (open_font(a.fontpath, p * a.scale)) {
	case let nf: *opaque =>
		const old = ttf_get_font_line_skip(a.efont): f32;
		ttf_close_font(a.efont);
		a.efont = nf;
		a.ed_pt = p;
		const k = (ttf_get_font_line_skip(nf): f32) / old;
		a.v.scroll_y *= k;
		a.v.target_y *= k;
		a.v.scroll_x *= k;
		a.v.target_x *= k;
		view_invalidate(&a.v);
		const msg = fmt::asprintf("Text size {}%", ((p / FONT_PT * 100.0f32 + 0.5f32): int))!;
		defer free(msg);
		say(a, msg);
	case null =>
		say(a, "Could not change the text size");
	};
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
