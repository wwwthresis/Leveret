// Interface around the editor: toolbar with menus, project panel (file tree with resizable width),
// status bar, name input dialog, "About Leveret" window and popup messages.

use anim;
use fmt;
use paths;
use strings;
use theme;
use tree;
use types::c;

def VERSION: str = "1.0";

def TOOLBAR_H: f32 = 46.0;
def STATUS_H: f32 = 26.0;
def TAB_H: f32 = 34.0;
def SB_MIN: f32 = 160.0;
def SB_DEFAULT: f32 = 250.0;

type action = enum u8 {
	NONE,
	SIDEBAR,
	MENU_FILE,
	MENU_PROJECT,
	NEW_FILE,
	OPEN_FILE,
	SAVE,
	SAVE_AS,
	RENAME,
	OPEN_PROJECT,
	NEW_PROJECT,
	NEW_FOLDER,
	REFRESH,
	UNDO,
	REDO,
	OPACITY,
	ABOUT,
	TREE_ROW,
	SPLITTER,
	CLOSE_ABOUT,
	PROMPT_CANCEL,
	DISMISS,
	EDITOR,
	FIND,
	FIND_NEXT,
	FIND_PREV,
	FIND_CLOSE,
	TAB_SELECT,
	TAB_CLOSE,
	TAB_NEW,
	TAB_CLOSE_ACTIVE,
	GOTO_LINE,
	FOCUS_FIND,
	FOCUS_REPLACE,
	REPLACE_ONE,
	REPLACE_ALL,
	FIND_TOGGLE,
};

type hit = struct {
	act: action,
	arg: size,
	x: f32,
	y: f32,
	w: f32,
	h: f32,
};

// Cache of interface string textures.
type tentry = struct {
	key: str,
	tex: nullable *opaque,
	w: f32,
	h: f32,
};

type item = struct {
	label: str,
	hint: str,
	act: action,
};

const file_items: [_]item = [
	item { label = "New file", hint = "Ctrl+N", act = action::NEW_FILE },
	item { label = "Open…", hint = "Ctrl+O", act = action::OPEN_FILE },
	item { label = "Save", hint = "Ctrl+S", act = action::SAVE },
	item { label = "Save as…", hint = "Ctrl+Shift+S", act = action::SAVE_AS },
	item { label = "Rename", hint = "F2", act = action::RENAME },
	item { label = "Close tab", hint = "Ctrl+W", act = action::TAB_CLOSE_ACTIVE },
	item { label = "Find…", hint = "Ctrl+F", act = action::FIND },
	item { label = "Go to line…", hint = "Ctrl+G", act = action::GOTO_LINE },
];

const project_items: [_]item = [
	item { label = "Open folder…", hint = "Ctrl+Shift+O", act = action::OPEN_PROJECT },
	item { label = "New project…", hint = "", act = action::NEW_PROJECT },
	item { label = "New folder", hint = "", act = action::NEW_FOLDER },
	item { label = "Refresh tree", hint = "", act = action::REFRESH },
];

// How many parts of the window the project panel may take.
def SB_MAX_FRACTION: f32 = 0.5;

type ui = struct {
	cache: []tentry,
	hits: []hit,
	verts: []vertex,
	hover: [64]f32,
	dt: f32,
	busy: bool,

	// Mouse in buffer pixels.
	mx: f32,
	my: f32,

	// Project panel. Width is stored in "logical" pixels (without scale).
	sb_open: bool,
	sb_target: f32,
	sb_cur: f32,
	dragging: bool,
	tree_scroll: f32,
	tree_scroll_cur: f32,
	tr: tree::tree,
	has_tree: bool,
	sel_path: str,
	picked: size,
	// Atlas of file/folder icons (null if assets/icons.bmp is missing).
	icons: nullable *opaque,

	// Tab bar. The strings are borrowed from the documents and refilled each frame.
	tab_paths: []str,
	tab_mod: []bool,
	tab_active: size,

	// Dropdown menu: NONE, MENU_FILE or MENU_PROJECT.
	menu: action,
	menu_x: [2]f32,

	// Input dialog.
	prompt: bool,
	prompt_kind: action,
	prompt_title: str,
	prompt_hint: str,
	prompt_text: []u8,
	prompt_k: f32,

	// Find bar (not modal: the editor stays visible and keeps its selection).
	find: bool,
	find_text: []u8,
	// Replace row of the find bar: its text, whether it is shown, and which field has the focus.
	repl_text: []u8,
	find_replace: bool,
	focus_repl: bool,
	find_k: f32,
	// Number of matches and the 1-based number of the current one (0 = none).
	find_total: size,
	find_index: size,
	// Editor rectangle from the last layout.
	ed_x: f32,
	ed_y: f32,
	ed_w: f32,
	ed_h: f32,

	about: bool,
	about_k: f32,

	toast: str,
	toast_t: f32,

	// Data for the status bar and current file highlight (filled in by main).
	file_path: str,
	lang_name: str,
	modified: bool,
	line: size,
	col: size,
	opacity_pct: u32,
};

fn ui_new() ui = {
	return ui {
		cache = [],
		hits = [],
		verts = [],
		hover = [0.0...],
		dt = 0.016,
		busy = false,
		mx = -1.0,
		my = -1.0,
		sb_open = true,
		sb_target = SB_DEFAULT,
		sb_cur = 0.0,
		dragging = false,
		tree_scroll = 0.0,
		tree_scroll_cur = 0.0,
		tr = tree::tree { root = "", entries = [], opened = [] },
		has_tree = false,
		sel_path = "",
		picked = 0,
		icons = null,
		tab_paths = [],
		tab_mod = [],
		tab_active = 0,
		menu = action::NONE,
		menu_x = [0.0, 0.0],
		prompt = false,
		prompt_kind = action::NONE,
		prompt_title = "",
		prompt_hint = "",
		prompt_text = [],
		prompt_k = 0.0,
		find = false,
		find_text = [],
		repl_text = [],
		find_replace = false,
		focus_repl = false,
		find_k = 0.0,
		find_total = 0,
		find_index = 0,
		ed_x = 0.0,
		ed_y = 0.0,
		ed_w = 0.0,
		ed_h = 0.0,
		about = false,
		about_k = 0.0,
		toast = "",
		toast_t = 0.0,
		file_path = "",
		lang_name = "Text",
		modified = false,
		line = 1,
		col = 1,
		opacity_pct = 92,
	};
};

// Clears the text texture cache (the font changed).
fn ui_flush(u: *ui) void = {
	for (let i = 0z; i < len(u.cache); i += 1) {
		match (u.cache[i].tex) {
		case let t: *opaque =>
			sdl_destroy_texture(t);
		case null => void;
		};
		free(u.cache[i].key);
	};
	delete(u.cache[..]);
};

fn ui_finish(u: *ui) void = {
	ui_flush(u);
	match (u.icons) {
	case let t: *opaque =>
		sdl_destroy_texture(t);
	case null => void;
	};
	if (u.has_tree) {
		tree::finish(&u.tr);
	};
	free(u.cache);
	free(u.hits);
	free(u.tab_paths);
	free(u.tab_mod);
	free(u.verts);
	free(u.prompt_text);
	free(u.find_text);
	free(u.repl_text);
	if (len(u.sel_path) > 0) {
		free(u.sel_path);
	};
	if (len(u.toast) > 0) {
		free(u.toast);
	};
};

// ---- state managed by main ----

// Opens a project: the root directory is shown as a tree. root may not exist, in which case the
// tree is empty.
fn ui_set_project(u: *ui, root: str) void = {
	if (u.has_tree) {
		tree::finish(&u.tr);
	};
	u.tr = tree::new(root);
	u.has_tree = true;
	u.tree_scroll = 0.0;
	u.tree_scroll_cur = 0.0;
	u.sb_open = true;
};

fn ui_refresh(u: *ui) void = {
	if (u.has_tree) {
		tree::rescan(&u.tr);
	};
};

fn ui_select(u: *ui, path: str) void = {
	if (len(u.sel_path) > 0) {
		free(u.sel_path);
	};
	u.sel_path = strings::dup(path)!;
};

fn ui_toast(u: *ui, msg: str) void = {
	if (len(u.toast) > 0) {
		free(u.toast);
	};
	u.toast = strings::dup(msg)!;
	u.toast_t = 2.8;
};

fn ui_open_prompt(u: *ui, kind: action, title: str, hint: str, initial: str) void = {
	u.prompt = true;
	u.prompt_kind = kind;
	u.prompt_title = title;
	u.prompt_hint = hint;
	delete(u.prompt_text[..]);
	append(u.prompt_text, strings::toutf8(initial)...)!;
	u.prompt_k = 0.0;
	u.menu = action::NONE;
};

fn ui_close_prompt(u: *ui) void = {
	u.prompt = false;
	u.prompt_kind = action::NONE;
};

// Dialog text as a string (empty if invalid UTF-8 was pasted).
fn ui_prompt_str(u: *ui) str = {
	match (strings::fromutf8(u.prompt_text)) {
	case let s: str =>
		return s;
	case =>
		return "";
	};
};

// Removes the last character (whole, accounting for UTF-8).
fn ui_prompt_backspace(u: *ui) void = {
	let n = len(u.prompt_text);
	if (n == 0) {
		return;
	};
	n -= 1;
	for (n > 0 && (u.prompt_text[n] & 0xC0) == 0x80) {
		n -= 1;
	};
	delete(u.prompt_text[n..]);
};

fn ui_prompt_insert(u: *ui, s: []u8) void = {
	// The dialog is single-line: line breaks are discarded.
	for (let i = 0z; i < len(s); i += 1) {
		if (s[i] != 10 && s[i] != 13) {
			append(u.prompt_text, s[i])!;
		};
	};
};

fn ui_modal(u: *ui) bool = u.prompt || u.about;

// ---- mouse ----

fn inside(x: f32, y: f32, h: *hit) bool =
	x >= h.x && x < h.x + h.w && y >= h.y && y < h.y + h.h;

// Topmost area under the point (an area drawn later lies above).
fn hit_at(u: *ui, x: f32, y: f32) (size | void) = {
	for (let i = len(u.hits); i > 0; i -= 1) {
		if (inside(x, y, &u.hits[i - 1])) {
			return i - 1;
		};
	};
	return void;
};

// Mouse movement (x, y in buffer pixels).
fn ui_mouse_move(u: *ui, x: f32, y: f32, scale: f32, win_w: f32) void = {
	u.mx = x;
	u.my = y;
	if (u.dragging) {
		const max_w = win_w / scale * SB_MAX_FRACTION;
		let w = x / scale;
		if (w < SB_MIN) {
			w = SB_MIN;
		};
		if (w > max_w && max_w > SB_MIN) {
			w = max_w;
		};
		u.sb_target = w;
	};
};

fn ui_mouse_up(u: *ui) void = {
	u.dragging = false;
};

// Mouse button press.
fn ui_mouse_down(u: *ui, x: f32, y: f32) action = {
	u.mx = x;
	u.my = y;
	const idx = match (hit_at(u, x, y)) {
	case let i: size =>
		yield i;
	case void =>
		// Nothing of the interface is under the mouse: the click is for the editor
		// (unless it only closes an open menu).
		if (u.menu != action::NONE) {
			u.menu = action::NONE;
			return action::NONE;
		};
		return action::EDITOR;
	};
	const h = u.hits[idx];
	switch (h.act) {
	case action::SPLITTER =>
		u.dragging = true;
		return action::NONE;
	case action::DISMISS =>
		u.menu = action::NONE;
		return action::NONE;
	case action::MENU_FILE, action::MENU_PROJECT =>
		if (u.menu == h.act) {
			u.menu = action::NONE;
		} else {
			u.menu = h.act;
		};
		return action::NONE;
	case action::TREE_ROW =>
		u.menu = action::NONE;
		u.picked = h.arg;
		if (h.arg < len(u.tr.entries)) {
			ui_select(u, u.tr.entries[h.arg].path);
		};
		return action::TREE_ROW;
	case action::TAB_SELECT, action::TAB_CLOSE =>
		u.menu = action::NONE;
		u.picked = h.arg;
		return h.act;
	case action::NONE =>
		return action::NONE;
	case =>
		u.menu = action::NONE;
		return h.act;
	};
};

fn ui_wheel(u: *ui, dy: f32, lh: f32) bool = {
	if (!u.has_tree || u.sb_cur < 4.0f32 || u.mx > u.sb_cur) {
		return false;
	};
	u.tree_scroll -= dy * 3.0f32 * lh;
	return true;
};

// ---- drawing: primitives ----

fn clampf(a: f32) f32 = anim::clamp01(a);

fn mix(a: theme::rgb, b: theme::rgb, t: f32) theme::rgb = {
	const k = clampf(t);
	return theme::rgb {
		r = ((a.r: f32) + ((b.r: f32) - (a.r: f32)) * k): u8,
		g = ((a.g: f32) + ((b.g: f32) - (a.g: f32)) * k): u8,
		b = ((a.b: f32) + ((b.b: f32) - (a.b: f32)) * k): u8,
	};
};

fn fill(ren: *opaque, x: f32, y: f32, w: f32, h: f32, col: theme::rgb, a: f32) void = {
	if (w <= 0.0f32 || h <= 0.0f32) {
		return;
	};
	sdl_set_render_draw_color(ren, col.r, col.g, col.b, (clampf(a) * 255.0f32): u8);
	const r = frect { x = x, y = y, w = w, h = h };
	sdl_render_fill_rect(ren, &r);
};
