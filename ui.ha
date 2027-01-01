// Interface around the editor: toolbar with menus, project panel (file tree with resizable width),
// status bar, name input dialog, "About Leveret" window and popup messages.

use charset;
use anim;
use fmt;
use fuzzy;
use git;
use paths;
use strings;
use theme;
use tree;
use types::c;

def VERSION: str = "1.7";

def TOOLBAR_H: f32 = 46.0;
def STATUS_H: f32 = 26.0;
def TAB_H: f32 = 34.0;
def SB_MIN: f32 = 160.0;
def SB_DEFAULT: f32 = 250.0;

type action = enum u8 {
	NONE,
	SIDEBAR,
	MENU_FILE,
	MENU_EDIT,
	MENU_PROJECT,
	NEW_FILE,
	OPEN_FILE,
	SAVE,
	SAVE_AS,
	RELOAD,
	TERMINAL,
	EXTERNAL_TERMINAL,
	OPEN_RECENT,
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
	GRAPH,
	GRAPH_FIT,
	GRAPH_RELAYOUT,
	GRAPH_REFRESH,
	GRAPH_OPEN,
	GRAPH_EDIT,
	GRAPH_FOCUS,
	GRAPH_TESTS,
	GRAPH_KINDS,
	GRAPH_COLOR,
	GRAPH_DEPTH,
	GRAPH_DIR,
	GRAPH_LAYOUT,
	GIT_STAGE,
	GIT_REVERT,
	GIT_NEXT,
	GIT_PREV,
	GIT_CLOSE,
	GIT_STAGE_FILE,
	GIT_UNSTAGE_FILE,
	GIT_PANEL,
	GIT_PASS,
	SB_FILES,
	SB_GIT,
	GIT_MSG,
	GIT_COMMIT,
	GIT_ROW,
	GIT_STAGE_ONE,
	GIT_UNSTAGE_ONE,
	GIT_STAGE_ALL,
	GIT_UNSTAGE_ALL,
	THEME,
	TRUST,
	TRUST_FOLDER,
	CHARSET,
	MENU_TREE,
	GRAVE_NOTE,
	GRAVE_ADD,
	GRAVE_OPEN,
	GRAVE_BODY,
	GRAVE_OLDER,
	GRAVE_NEWER,
	GRAVE_COPY,
	GRAVE_FORGET,
	GRAVE_CLOSE,
	LSP_LIST,
	PREVIEW,
	PREVIEW_SIDE,
	PREVIEW_CHIP,
	PET,
	ACTIVITY,
	CLOSE_ACTIVITY,
	DELETE,
	REPLACE_PROJECT,
	REPLACE_WITH,
	REPLACE_GO,
	QUICK_OPEN,
	LIST_ROW,
	SEARCH,
	SEARCH_HIT,
	SPLIT,
	BUILD,
	BUILD_RUN,
	NOTICES,
	NOTE_ROW,
	NOTES_CLEAR,
	CARD_OPEN,
	CARD_CLOSE,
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
	item { label = "Reload from disk", hint = "Ctrl+Shift+R", act = action::RELOAD },
	item { label = "Rename", hint = "F2", act = action::RENAME },
	item { label = "Delete file", hint = "", act = action::DELETE },
	item { label = "Close tab", hint = "Ctrl+W", act = action::TAB_CLOSE_ACTIVE },
];

const tree_items: [_]item = [
	item { label = "New file", hint = "", act = action::NEW_FILE },
	item { label = "New folder", hint = "", act = action::NEW_FOLDER },
	item { label = "Rename", hint = "F2", act = action::RENAME },
	item { label = "Delete", hint = "", act = action::DELETE },
];

const edit_items: [_]item = [
	item { label = "Undo", hint = "Ctrl+Z", act = action::UNDO },
	item { label = "Redo", hint = "Ctrl+Y", act = action::REDO },
	item { label = "Find and replace…", hint = "Ctrl+F", act = action::FIND },
	item { label = "Go to line…", hint = "Ctrl+G", act = action::GOTO_LINE },
	item { label = "Split editor", hint = "Ctrl+\\", act = action::SPLIT },
	item { label = "Preview", hint = "Ctrl+Shift+V", act = action::PREVIEW },
	item { label = "Preview to the side", hint = "", act = action::PREVIEW_SIDE },
	item { label = "Search in project…", hint = "Ctrl+Shift+F", act = action::SEARCH },
	item { label = "Replace in project…", hint = "Ctrl+Shift+H", act = action::REPLACE_PROJECT },
	item { label = "Record as failed attempt…", hint = "", act = action::GRAVE_ADD },
	item { label = "Stage file", hint = "", act = action::GIT_STAGE_FILE },
	item { label = "Unstage file", hint = "", act = action::GIT_UNSTAGE_FILE },
];

const project_items: [_]item = [
	item { label = "Open folder…", hint = "Ctrl+Shift+O", act = action::OPEN_PROJECT },
	item { label = "New project…", hint = "", act = action::NEW_PROJECT },
	item { label = "New folder", hint = "", act = action::NEW_FOLDER },
	item { label = "Refresh tree", hint = "", act = action::REFRESH },
	item { label = "Build", hint = "Ctrl+Shift+B", act = action::BUILD_RUN },
	item { label = "Terminal", hint = "Ctrl+`", act = action::TERMINAL },
	item { label = "Open in external terminal", hint = "", act = action::EXTERNAL_TERMINAL },
	item { label = "Quick open…", hint = "Ctrl+P", act = action::QUICK_OPEN },
	item { label = "Choose theme…", hint = "", act = action::THEME },
	item { label = "Window opacity", hint = "", act = action::OPACITY },
	item { label = "Language servers…", hint = "", act = action::LSP_LIST },
	item { label = "Activity…", hint = "", act = action::ACTIVITY },
	item { label = "Trust folder…", hint = "", act = action::TRUST_FOLDER },
	item { label = "About Leveret", hint = "", act = action::ABOUT },
];

// How many parts of the window the project panel may take.
def SB_MAX_FRACTION: f32 = 0.5;

type ui = struct {
	cache: []tentry,
	hits: []hit,
	verts: []vertex,
	hover: [128]f32,
	dt: f32,
	busy: bool,

	// Language server status for the status bar: name, state (0 none, 1 starting, 2 ready), counts.
	lsp_name: str,
	lsp_state: u8,
	lsp_err: size,
	lsp_warn: size,

	// Git for the tree colors and the status bar; the repository is owned by gitui.
	// there is a repository here, but its folder is not trusted yet
	git_locked: bool,
	repo: nullable *git::repo,
	git_branch: str,
	git_ahead: size,
	git_behind: size,
	git_staged: size,
	git_changed: size,
	git_conflict: size,

	// Mouse in buffer pixels.
	mx: f32,
	my: f32,

	// Project panel. Width is stored in "logical" pixels (without scale).
	sb_open: bool,
	// 0 shows the file tree, 1 the git tab.
	sb_mode: u8,
	// Commit message (UTF-8, may hold line breaks), whether the field has the keyboard,
	// and git's last complaint.
	cmsg: []u8,
	cmsg_focus: bool,
	git_err: []u8,
	sb_target: f32,
	sb_cur: f32,
	dragging: bool,
	tree_scroll: f32,
	tree_scroll_cur: f32,
	tr: tree::tree,
	has_tree: bool,
	// bumped whenever files may have appeared or gone
	tree_gen: u64,
	sel_path: str,
	picked: size,
	// Graph mode is on (the toolbar button is lit).
	graph_on: bool,
	term_on: bool,
	build_on: bool,
	// Atlas of file/folder icons (null if assets/icons.bmp is missing).
	icons: nullable *opaque,

	// Tab bar. The strings are borrowed from the documents and refilled each frame.
	tab_paths: []str,
	// Recent files and folders for the File menu (borrowed from the app).
	recent: []str,
	tab_mod: []bool,
	tab_active: size,

	// Dropdown menu: NONE, MENU_FILE or MENU_PROJECT.
	menu: action,
	menu_x: [3]f32,
	// Where the right-click menu of the tree was opened.
	menu_tx: f32,
	menu_ty: f32,

	// Input dialog.
	prompt: bool,
	prompt_kind: action,
	prompt_title: str,
	prompt_hint: str,
	prompt_text: []u8,
	// Shown as dots and wiped on close (passphrases).
	prompt_secret: bool,
	prompt_k: f32,
	// A prompt with a list under the field: the entries, the ones matching the text (best first),
	// the highlighted row and the first row shown.
	// Retro look (theme style): square shapes, bevels, gradients. Set from the theme every frame.
	retro: bool,
	// Drawing the toolbar, whose buttons sit on the blue chrome.
	chrome_on: bool,
	list_on: bool,
	list_items: []str,
	list_hits: []size,
	list_sel: size,
	list_top: size,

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
	activity: bool,
	about_k: f32,

	toast: str,
	toast_t: f32,
	notes: []note,
	cards: []popup,
	note_scroll: f32,

	// Data for the status bar and current file highlight (filled in by main).
	file_path: str,
	lang_name: str,
	modified: bool,
	crlf: bool,
	enc: charset::kind,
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
		lsp_name = "",
		lsp_state = 0,
		lsp_err = 0,
		lsp_warn = 0,
		repo = null,
		git_locked = false,
		git_branch = "",
		git_ahead = 0,
		git_behind = 0,
		git_staged = 0,
		git_changed = 0,
		git_conflict = 0,
		mx = -1.0,
		my = -1.0,
		sb_open = true,
		sb_mode = 0,
		cmsg = [],
		cmsg_focus = false,
		git_err = [],
		sb_target = SB_DEFAULT,
		sb_cur = 0.0,
		dragging = false,
		tree_scroll = 0.0,
		tree_scroll_cur = 0.0,
		tr = tree::tree { root = "", entries = [], opened = [] },
		has_tree = false,
		tree_gen = 0,
		sel_path = "",
		picked = 0,
		icons = null,
		graph_on = false,
		term_on = false,
		build_on = false,
		tab_paths = [],
		recent = [],
		tab_mod = [],
		tab_active = 0,
		menu = action::NONE,
		menu_x = [0.0, 0.0, 0.0],
		menu_tx = 0.0,
		menu_ty = 0.0,
		prompt = false,
		prompt_kind = action::NONE,
		prompt_title = "",
		prompt_hint = "",
		prompt_text = [],
		prompt_secret = false,
		prompt_k = 0.0,
		retro = false,
		chrome_on = false,
		list_on = false,
		list_items = [],
		list_hits = [],
		list_sel = 0,
		list_top = 0,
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
		activity = false,
		about_k = 0.0,
		toast = "",
		toast_t = 0.0,
		notes = [],
		cards = [],
		note_scroll = 0.0,
		file_path = "",
		lang_name = "Text",
		modified = false,
		crlf = false,
		enc = charset::kind::UTF8,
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
	free_list(u);
	free(u.cmsg);
	free(u.git_err);
	free(u.find_text);
	free(u.repl_text);
	if (len(u.sel_path) > 0) {
		free(u.sel_path);
	};
	if (len(u.toast) > 0) {
		free(u.toast);
	};
	notes_finish(u);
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
	u.tree_gen += 1;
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
	u.prompt_secret = false;
	u.prompt_k = 0.0;
	u.menu = action::NONE;
};

// Opens a prompt that picks from a list; takes the items. Typing filters them.
fn ui_open_list(u: *ui, kind: action, title: str, hint: str, items: []str) void = {
	ui_open_prompt(u, kind, title, hint, "");
	free_list(u);
	u.list_on = true;
	u.list_items = items;
	ui_list_refilter(u);
};

fn free_list(u: *ui) void = {
	for (let i = 0z; i < len(u.list_items); i += 1) {
		free(u.list_items[i]);
	};
	free(u.list_items);
	u.list_items = [];
	free(u.list_hits);
	u.list_hits = [];
	u.list_on = false;
	u.list_sel = 0;
	u.list_top = 0;
};

def LIST_ROWS: size = 10;
def LIST_MAX: size = 200;

fn ui_list_refilter(u: *ui) void = {
	free(u.list_hits);
	u.list_hits = fuzzy::rank(ui_prompt_str(u), u.list_items, LIST_MAX);
	u.list_sel = 0;
	u.list_top = 0;
};

// Moves the highlight by delta rows, staying inside the list and scrolling to keep it visible.
fn ui_list_move(u: *ui, delta: int) void = {
	const n = len(u.list_hits);
	if (n == 0) {
		return;
	};
	let at = u.list_sel: int + delta;
	if (at < 0) {
		at = 0;
	};
	if (at > (n: int) - 1) {
		at = (n: int) - 1;
	};
	u.list_sel = at: size;
	if (u.list_sel < u.list_top) {
		u.list_top = u.list_sel;
	};
	if (u.list_sel >= u.list_top + LIST_ROWS) {
		u.list_top = u.list_sel + 1 - LIST_ROWS;
	};
};

// Position of the highlighted entry in the list given to ui_open_list.
fn ui_list_index(u: *ui) (size | void) = {
	if (u.list_sel >= len(u.list_hits)) {
		return void;
	};
	return u.list_hits[u.list_sel];
};

// The entry under the highlight.
fn ui_list_current(u: *ui) (str | void) = {
	if (u.list_sel >= len(u.list_hits)) {
		return void;
	};
	return u.list_items[u.list_hits[u.list_sel]];
};

fn ui_close_prompt(u: *ui) void = {
	u.prompt = false;
	u.prompt_kind = action::NONE;
	free_list(u);
	if (u.prompt_secret) {
		for (let i = 0z; i < len(u.prompt_text); i += 1) {
			u.prompt_text[i] = 0;
		};
		delete(u.prompt_text[..]);
		u.prompt_secret = false;
	};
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
	if (u.list_on) {
		ui_list_refilter(u);
	};
};

// One dot per character, so a secret never reaches the text cache.
fn dots(text: []u8) str = {
	let out: []u8 = [];
	for (let c .. text) {
		if ((c & 0xC0) != 0x80) {
			append(out, strings::toutf8("•")...)!;
		};
	};
	return strings::fromutf8_unsafe(out);
};

fn ui_prompt_insert(u: *ui, s: []u8) void = {
	// The dialog is single-line: line breaks are discarded.
	for (let i = 0z; i < len(s); i += 1) {
		if (s[i] != 10 && s[i] != 13) {
			append(u.prompt_text, s[i])!;
		};
	};
	if (u.list_on) {
		ui_list_refilter(u);
	};
};

fn ui_cmsg_insert(u: *ui, s: []u8) void = {
	append(u.cmsg, s...)!;
	delete(u.git_err[..]);
};

fn ui_cmsg_backspace(u: *ui) void = {
	let n = len(u.cmsg);
	if (n == 0) {
		return;
	};
	n -= 1;
	for (n > 0 && (u.cmsg[n] & 0xC0) == 0x80) {
		n -= 1;
	};
	delete(u.cmsg[n..]);
};

fn ui_modal(u: *ui) bool = u.prompt || u.about || u.activity;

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
// A right click: on a tree row it opens the row's menu. False when it hit something else.
fn ui_context(u: *ui, x: f32, y: f32) bool = {
	u.mx = x;
	u.my = y;
	const idx = match (hit_at(u, x, y)) {
	case let i: size =>
		yield i;
	case void =>
		return false;
	};
	const h = u.hits[idx];
	if (h.act != action::TREE_ROW || h.arg >= len(u.tr.entries)) {
		return false;
	};
	u.picked = h.arg;
	ui_select(u, u.tr.entries[h.arg].path);
	u.menu = action::MENU_TREE;
	u.menu_tx = x;
	u.menu_ty = y;
	return true;
};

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
	case action::MENU_FILE, action::MENU_EDIT, action::MENU_PROJECT, action::NOTICES =>
		if (u.menu == h.act) {
			u.menu = action::NONE;
		} else {
			u.menu = h.act;
			if (h.act == action::NOTICES) {
				notes_open(u);
			};
		};
		return action::NONE;
	case action::TREE_ROW =>
		u.menu = action::NONE;
		u.picked = h.arg;
		if (h.arg < len(u.tr.entries)) {
			ui_select(u, u.tr.entries[h.arg].path);
		};
		return action::TREE_ROW;
	case action::TAB_SELECT, action::TAB_CLOSE, action::OPEN_RECENT,
			action::GIT_ROW, action::GIT_STAGE_ONE, action::GIT_UNSTAGE_ONE, action::LIST_ROW,
			action::NOTE_ROW, action::CARD_OPEN, action::CARD_CLOSE, action::PREVIEW_CHIP =>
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
	if (u.menu == action::NOTICES) {
		u.note_scroll -= dy * 3.0f32 * lh;
		return true;
	};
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

const WHITE: theme::rgb = theme::rgb { r = 255, g = 255, b = 255 };
const BLACK: theme::rgb = theme::rgb { r = 0, g = 0, b = 0 };

// Vertical gradient in 2px steps, enough for bars a few dozen pixels tall.
fn vgrad(ren: *opaque, x: f32, y: f32, w: f32, h: f32, top: theme::rgb, bot: theme::rgb, a: f32) void = {
	const n = ((h / 2.0f32): int) + 1;
	for (let i = 0; i < n; i += 1) {
		const t = (i: f32) / (n: f32);
		const yy = y + (i: f32) * 2.0f32;
		const hh = if (yy + 2.0f32 > y + h) y + h - yy else 2.0f32;
		fill(ren, x, yy, w, hh, mix(top, bot, t), a);
	};
};

// One pixel outline inside the rectangle.
fn outline(ren: *opaque, x: f32, y: f32, w: f32, h: f32, col: theme::rgb, a: f32) void = {
	fill(ren, x, y, w, 1.0f32, col, a);
	fill(ren, x, y + h - 1.0f32, w, 1.0f32, col, a);
	fill(ren, x, y + 1.0f32, 1.0f32, h - 2.0f32, col, a);
	fill(ren, x + w - 1.0f32, y + 1.0f32, 1.0f32, h - 2.0f32, col, a);
};

// Glass button: a bright upper half over a flatter lower half.
fn gloss(ren: *opaque, x: f32, y: f32, w: f32, h: f32, col: theme::rgb, a: f32) void = {
	fill(ren, x, y, w, h / 2.0f32, col, a * 0.55f32);
	fill(ren, x, y + h / 2.0f32, w, h / 2.0f32, col, a * 0.2f32);
};

fn is_light(th: *theme::theme) bool = {
	return ((th.bg.r: uint) * 3 + (th.bg.g: uint) * 6 + (th.bg.b: uint)) / 10 > 128;
};

// Retro chrome (toolbar, dialog title bars): old-web blue on light themes, deep steel on dark.
fn chrome_top(th: *theme::theme) theme::rgb = {
	if (is_light(th)) {
		return mix(th.accent, WHITE, 0.14f32);
	};
	return mix(th.accent, BLACK, 0.5f32);
};

fn chrome_bot(th: *theme::theme) theme::rgb = {
	if (is_light(th)) {
		return mix(th.accent, BLACK, 0.22f32);
	};
	return mix(th.accent, BLACK, 0.72f32);
};

fn chrome_fg(th: *theme::theme) theme::rgb = mix(WHITE, th.accent, 0.08f32);

// Status bar and tab strip: a soft top-to-bottom shade of the window color.
fn bar_top(th: *theme::theme) theme::rgb = {
	if (is_light(th)) {
		return mix(th.bg, WHITE, 0.65f32);
	};
	return mix(th.bg, WHITE, 0.08f32);
};

fn bar_bot(th: *theme::theme) theme::rgb = {
	if (is_light(th)) {
		return mix(th.bg, th.accent, 0.14f32);
	};
	return mix(th.bg, BLACK, 0.2f32);
};

fn edge(th: *theme::theme) theme::rgb = mix(th.bg, th.fg, 0.38f32);

// Pale blue "selected" box of old file managers and menus.
fn lit_box(ren: *opaque, x: f32, y: f32, w: f32, h: f32, th: *theme::theme, strength: f32) void = {
	vgrad(ren, x, y, w, h, mix(th.bg, th.accent, 0.12f32 + 0.2f32 * strength),
		mix(th.bg, th.accent, 0.22f32 + 0.3f32 * strength), 1.0f32);
	outline(ren, x, y, w, h, th.accent, 0.35f32 + 0.45f32 * strength);
};

const ARC_C: [5]f32 = [1.0, 0.9239, 0.7071, 0.3827, 0.0];
const ARC_S: [5]f32 = [0.0, 0.3827, 0.7071, 0.9239, 1.0];

fn push_vertex(u: *ui, x: f32, y: f32, col: theme::rgb, a: f32) void = {
	append(u.verts, vertex {
		x = x,
		y = y,
		r = (col.r: f32) / 255.0f32,
		g = (col.g: f32) / 255.0f32,
		b = (col.b: f32) / 255.0f32,
		a = clampf(a),
		tu = 0.0,
		tv = 0.0,
	})!;
};

// Rounded rectangle: a fan from the center along the perimeter (5 points per corner).
fn rrect(u: *ui, ren: *opaque, x: f32, y: f32, w: f32, h: f32, r: f32, col: theme::rgb, a: f32) void = {
	if (w <= 0.0f32 || h <= 0.0f32 || a <= 0.0f32) {
		return;
	};
	if (u.retro) {
		fill(ren, x, y, w, h, col, a);
		return;
	};
	let rad = r;
	if (rad > w / 2.0f32) {
		rad = w / 2.0f32;
	};
	if (rad > h / 2.0f32) {
		rad = h / 2.0f32;
	};
	// Corners are kept small on purpose; only real circles (radius is half the side) stay round.
	const half = if (w < h) w / 2.0f32 else h / 2.0f32;
	if (rad < half - 0.5f32) {
		rad = rad * 0.3f32;
	};
	delete(u.verts[..]);
	push_vertex(u, x + w / 2.0f32, y + h / 2.0f32, col, a);
	for (let k = 0z; k < 5; k += 1) {
		push_vertex(u, x + rad - rad * ARC_C[k], y + rad - rad * ARC_S[k], col, a);
	};
	for (let k = 0z; k < 5; k += 1) {
		push_vertex(u, x + w - rad + rad * ARC_S[k], y + rad - rad * ARC_C[k], col, a);
	};
	for (let k = 0z; k < 5; k += 1) {
		push_vertex(u, x + w - rad + rad * ARC_C[k], y + h - rad + rad * ARC_S[k], col, a);
	};
	for (let k = 0z; k < 5; k += 1) {
		push_vertex(u, x + rad - rad * ARC_S[k], y + h - rad + rad * ARC_C[k], col, a);
	};
	let idx: [60]int = [0...];
	for (let i = 0; i < 20; i += 1) {
		idx[i * 3] = 0;
		idx[i * 3 + 1] = i + 1;
		idx[i * 3 + 2] = (i + 1) % 20 + 1;
	};
	sdl_render_geometry(ren, null, &u.verts[0], 21, &idx[0], 60);
};

// Arrow triangle: right (collapsed) or down (expanded).
fn arrow(u: *ui, ren: *opaque, cx: f32, cy: f32, s: f32, down: bool, col: theme::rgb, a: f32) void = {
	delete(u.verts[..]);
	if (down) {
		push_vertex(u, cx - s / 2.0f32, cy - s / 4.0f32, col, a);
		push_vertex(u, cx + s / 2.0f32, cy - s / 4.0f32, col, a);
		push_vertex(u, cx, cy + s / 2.0f32 - s / 4.0f32, col, a);
	} else {
		push_vertex(u, cx - s / 4.0f32, cy - s / 2.0f32, col, a);
		push_vertex(u, cx + s / 2.0f32 - s / 4.0f32, cy, col, a);
		push_vertex(u, cx - s / 4.0f32, cy + s / 2.0f32, col, a);
	};
	const idx: [3]int = [0, 1, 2];
	sdl_render_geometry(ren, null, &u.verts[0], 3, &idx[0], 3);
};

// ---- drawing: text ----

fn text_index(u: *ui, cv: *canvas, s: str) (size | void) = {
	if (len(s) == 0) {
		return void;
	};
	for (let i = 0z; i < len(u.cache); i += 1) {
		if (u.cache[i].key == s) {
			return i;
		};
	};
	if (len(u.cache) >= 200) {
		ui_flush(u);
	};
	const bytes = strings::toutf8(s);
	let tex: nullable *opaque = null;
	let w = 0.0f32;
	let h = 0.0f32;
	const white = color { r = 255, g = 255, b = 255, a = 255 };
	match (ttf_render_text_blended(cv.font, &bytes[0]: *const c::char, len(bytes), white)) {
	case let surf: *opaque =>
		tex = sdl_create_texture_from_surface(cv.ren, surf);
		sdl_destroy_surface(surf);
	case null => void;
	};
	match (tex) {
	case let t: *opaque =>
		sdl_get_texture_size(t, &w, &h);
	case null => void;
	};
	append(u.cache, tentry { key = strings::dup(s)!, tex = tex, w = w, h = h })!;
	return len(u.cache) - 1;
};

fn text_w(u: *ui, cv: *canvas, s: str) f32 = {
	match (text_index(u, cv, s)) {
	case let i: size =>
		return u.cache[i].w;
	case void =>
		return 0.0;
	};
};

// Draws a string with color col, returns its width.
fn draw_text(u: *ui, cv: *canvas, s: str, x: f32, y: f32, col: theme::rgb, a: f32) f32 = {
	let w = 0.0f32;
	match (text_index(u, cv, s)) {
	case let i: size =>
		const e = &u.cache[i];
		w = e.w;
		match (e.tex) {
		case let t: *opaque =>
			sdl_set_texture_color_mod(t, col.r, col.g, col.b);
			sdl_set_texture_alpha_mod(t, (clampf(a) * 255.0f32): u8);
			const dst = frect { x = x, y = y, w = e.w, h = e.h };
			sdl_render_texture(cv.ren, t, null, &dst);
		case null => void;
		};
	case void => void;
	};
	return w;
};

// ---- drawing: click areas ----

fn add_hit(u: *ui, act: action, arg: size, x: f32, y: f32, w: f32, h: f32) void = {
	append(u.hits, hit { act = act, arg = arg, x = x, y = y, w = w, h = h })!;
};

fn over(u: *ui, x: f32, y: f32, w: f32, h: f32) bool =
	!ui_modal(u) && u.mx >= x && u.mx < x + w && u.my >= y && u.my < y + h;

// Smooth hover highlight: a value 0..1 for this action.
fn hover_k(u: *ui, act: action, on: bool) f32 = {
	const i = (act: u8): size;
	let goal = 0.0f32;
	if (on) {
		goal = 1.0f32;
	};
	u.hover[i] = anim::approach(u.hover[i], goal, 18.0f32, u.dt, 0.01f32);
	if (u.hover[i] != goal) {
		u.busy = true;
	};
	return u.hover[i];
};

// ---- frame layout ----

// Editor rectangle after the panels have been drawn around it.
type layout = struct {
	x: f32,
	y: f32,
	w: f32,
	h: f32,
};

// Start of the frame: advances panel animations and returns the editor area.
fn ui_layout(u: *ui, cw: f32, ch: f32, scale: f32, dt: f32) layout = {
	u.dt = dt;
	u.busy = false;
	delete(u.hits[..]);

	const max_w = cw / scale * SB_MAX_FRACTION;
	if (u.sb_target > max_w && max_w > SB_MIN) {
		u.sb_target = max_w;
	};
	let goal = 0.0f32;
	if (u.sb_open) {
		goal = u.sb_target * scale;
	};
	if (u.dragging) {
		u.sb_cur = goal;
	} else {
		u.sb_cur = anim::approach(u.sb_cur, goal, 16.0f32, dt, 0.5f32);
		if (u.sb_cur != goal) {
			u.busy = true;
		};
	};

	if (u.prompt) {
		u.prompt_k = anim::approach(u.prompt_k, 1.0f32, 22.0f32, dt, 0.005f32);
		if (u.prompt_k != 1.0f32) {
			u.busy = true;
		};
	};
	let ag = 0.0f32;
	if (u.about) {
		ag = 1.0f32;
	};
	u.about_k = anim::approach(u.about_k, ag, 22.0f32, dt, 0.005f32);
	if (u.about_k != ag) {
		u.busy = true;
	};

	if (u.toast_t > 0.0f32) {
		u.toast_t -= dt;
		u.busy = true;
		if (u.toast_t < 0.0f32) {
			u.toast_t = 0.0;
		};
	};

	cards_step(u, dt);

	const top = (TOOLBAR_H + TAB_H) * scale;
	const bottom = STATUS_H * scale;
	u.ed_x = u.sb_cur;
	u.ed_y = top;
	u.ed_w = cw - u.sb_cur;
	u.ed_h = ch - top - bottom;
	if (u.find) {
		u.find_k = anim::approach(u.find_k, 1.0f32, 24.0f32, dt, 0.005f32);
	} else {
		u.find_k = anim::approach(u.find_k, 0.0f32, 24.0f32, dt, 0.005f32);
	};
	if (u.find_k != 0.0f32 && u.find_k != 1.0f32) {
		u.busy = true;
	};
	return layout { x = u.sb_cur, y = top, w = cw - u.sb_cur, h = ch - top - bottom };
};

// ---- drawing: panels ----

fn panel_color(th: *theme::theme, t: f32) theme::rgb = mix(th.bg, th.fg, t);

fn panel_alpha(th: *theme::theme) f32 = {
	if (th.retro) {
		return 1.0f32;
	};
	const a = th.opacity + 0.05f32;
	if (a > 1.0f32) {
		return 1.0f32;
	};
	return a;
};

// Toolbar button with a label.
fn tbutton(
	u: *ui,
	cv: *canvas,
	th: *theme::theme,
	act: action,
	label: str,
	x: f32,
	y: f32,
	h: f32,
	menu: bool,
	active: bool,
) f32 = {
	const s = cv.scale;
	const pad = 12.0f32 * s;
	const chev = if (menu) 14.0f32 * s else 0.0f32;
	const tw = text_w(u, cv, label);
	const w = tw + 2.0f32 * pad + chev;
	const k = hover_k(u, act, over(u, x, y, w, h));
	const chrome = th.retro && u.chrome_on;
	let fg = if (active) th.accent else th.fg;
	if (chrome) {
		fg = chrome_fg(th);
		if (active) {
			fill(cv.ren, x, y, w, h, BLACK, 0.28f32);
			outline(cv.ren, x, y, w, h, BLACK, 0.45f32);
		} else if (k > 0.01f32) {
			gloss(cv.ren, x, y, w, h, WHITE, 0.6f32 * k);
			outline(cv.ren, x, y, w, h, WHITE, 0.4f32 * k);
		};
	} else if (th.retro) {
		// a plain push button: shaded face, edge, blue edge under the pointer
		vgrad(cv.ren, x, y, w, h, bar_top(th), bar_bot(th), 1.0f32);
		outline(cv.ren, x, y, w, h, if (k > 0.3f32 || active) th.accent else edge(th), 1.0f32);
	} else {
		if (k > 0.01f32) {
			fill(cv.ren, x, y, w, h, th.fg, 0.07f32 * k);
		};
		if (active) {
			fill(cv.ren, x + 4.0f32 * s, y + h - 2.0f32 * s, w - 8.0f32 * s, 2.0f32 * s, th.accent, 1.0f32);
		};
	};
	const ty = y + (h - cv.lh) / 2.0f32;
	draw_text(u, cv, label, x + pad, ty, fg, 0.95f32);
	if (menu) {
		arrow(u, cv.ren, x + pad + tw + 8.0f32 * s, y + h / 2.0f32, 7.0f32 * s, true, fg, 0.7f32);
	};
	add_hit(u, act, 0, x, y, w, h);
	return w;
};

fn draw_toolbar(u: *ui, cv: *canvas, th: *theme::theme) void = {
	const s = cv.scale;
	const ren = cv.ren;
	const h = TOOLBAR_H * s;
	if (th.retro) {
		vgrad(ren, 0.0, 0.0, cv.w, h, chrome_top(th), chrome_bot(th), 1.0f32);
		fill(ren, 0.0, 0.0, cv.w, 1.0f32, WHITE, 0.3f32);
		fill(ren, 0.0, h - 1.0f32, cv.w, 1.0f32, BLACK, 0.45f32);
	} else {
		fill(ren, 0.0, 0.0, cv.w, h, panel_color(th, 0.07f32), panel_alpha(th));
		fill(ren, 0.0, h - 1.0f32, cv.w, 1.0f32, th.accent, 0.22f32);
	};
	add_hit(u, action::NONE, 0, 0.0, 0.0, cv.w, h);
	u.chrome_on = true;
	defer u.chrome_on = false;

	const bh = 30.0f32 * s;
	const by = (h - bh) / 2.0f32;
	let x = 10.0f32 * s;

	// Sidebar switch: three bars, flat.
	const k = hover_k(u, action::SIDEBAR, over(u, x, by, bh, bh));
	let bars = if (u.sb_open) th.accent else th.fg;
	if (th.retro) {
		bars = chrome_fg(th);
		if (u.sb_open) {
			fill(ren, x, by, bh, bh, BLACK, 0.28f32);
			outline(ren, x, by, bh, bh, BLACK, 0.45f32);
		} else if (k > 0.01f32) {
			gloss(ren, x, by, bh, bh, WHITE, 0.6f32 * k);
			outline(ren, x, by, bh, bh, WHITE, 0.4f32 * k);
		};
	} else if (k > 0.01f32) {
		fill(ren, x, by, bh, bh, th.fg, 0.07f32 * k);
	};
	for (let i = 0; i < 3; i += 1) {
		fill(ren, x + 8.0f32 * s, by + 9.0f32 * s + (i: f32) * 5.0f32 * s, bh - 16.0f32 * s, 2.0f32 * s, bars, 0.85f32);
	};
	add_hit(u, action::SIDEBAR, 0, x, by, bh, bh);
	x += bh + 8.0f32 * s;

	u.menu_x[0] = x;
	x += tbutton(u, cv, th, action::MENU_FILE, "File", x, by, bh, false, u.menu == action::MENU_FILE);
	u.menu_x[1] = x;
	x += tbutton(u, cv, th, action::MENU_EDIT, "Edit", x, by, bh, false, u.menu == action::MENU_EDIT);
	u.menu_x[2] = x;
	x += tbutton(u, cv, th, action::MENU_PROJECT, "Project", x, by, bh, false, u.menu == action::MENU_PROJECT);

	// Panels on the right, laid out right to left.
	let r = cv.w - 8.0f32 * s;
	r -= draw_bell(u, cv, th, r, by, bh);
	const toggles: [_](str, action, bool) = [
		("Git", action::GIT_PANEL, u.sb_open && u.sb_mode == 1),
		("Build", action::BUILD, u.build_on),
		("Terminal", action::TERMINAL, u.term_on),
		("Graph", action::GRAPH, u.graph_on),
		("Find", action::FIND, u.find),
	];
	for (let t .. toggles) {
		const tw = text_w(u, cv, t.0) + 24.0f32 * s;
		r -= tw;
		tbutton(u, cv, th, t.1, t.0, r, by, bh, false, t.2);
	};
};

fn name_of_file(path: str) str = {
	if (len(path) == 0) {
		return "[untitled]";
	};
	return paths::basename(path);
};

fn git_color(st: git::state) theme::rgb = switch (st) {
case git::state::MODIFIED => yield theme::rgb { r = 0xe5, g = 0xc0, b = 0x7b };
case git::state::ADDED, git::state::STAGED => yield theme::rgb { r = 0x7f, g = 0xc8, b = 0x8f };
case git::state::UNTRACKED => yield theme::rgb { r = 0x6f, g = 0xcf, b = 0xb0 };
case git::state::RENAMED => yield theme::rgb { r = 0x61, g = 0xaf, b = 0xef };
case git::state::DELETED => yield theme::rgb { r = 0xe0, g = 0x6c, b = 0x75 };
case git::state::CONFLICT => yield theme::rgb { r = 0xff, g = 0x7a, b = 0xb2 };
case => yield theme::rgb { r = 0x9a, g = 0xa5, b = 0xb1 };
};

fn git_letter(st: git::state) str = switch (st) {
case git::state::MODIFIED => yield "M";
case git::state::ADDED => yield "A";
case git::state::STAGED => yield "S";
case git::state::UNTRACKED => yield "U";
case git::state::RENAMED => yield "R";
case git::state::DELETED => yield "D";
case git::state::CONFLICT => yield "!";
case => yield "";
};

fn draw_status(u: *ui, cv: *canvas, th: *theme::theme) void = {
	const s = cv.scale;
	const ren = cv.ren;
	const h = STATUS_H * s;
	const y = cv.h - h;
	if (th.retro) {
		vgrad(ren, 0.0, y, cv.w, h, bar_top(th), bar_bot(th), 1.0f32);
		fill(ren, 0.0, y, cv.w, 1.0f32, edge(th), 1.0f32);
	} else {
		fill(ren, 0.0, y, cv.w, h, panel_color(th, 0.07f32), panel_alpha(th));
		fill(ren, 0.0, y, cv.w, 1.0f32, th.accent, 0.18f32);
	};
	add_hit(u, action::NONE, 0, 0.0, y, cv.w, h);
	const dim = mix(th.fg, th.bg, 0.35f32);
	const ty = y + (h - cv.lh) / 2.0f32;

	const pos = fmt::asprintf("Ln {}, Col {}", u.line, u.col)!;
	defer free(pos);
	let x = 14.0f32 * s;
	const pw = draw_text(u, cv, pos, x, ty, dim, 1.0f32);
	// Clicking the position opens "Go to line".
	add_hit(u, action::GOTO_LINE, 0, x - 6.0f32 * s, y, pw + 12.0f32 * s, h);
	x += pw + 18.0f32 * s;
	const ew = draw_text(u, cv, charset::name(u.enc), x, ty, dim, 1.0f32);
	add_hit(u, action::CHARSET, 0, x - 6.0f32 * s, y, ew + 12.0f32 * s, h);
	x += ew + 14.0f32 * s;
	x += draw_text(u, cv, if (u.crlf) "CRLF" else "LF", x, ty, dim, 1.0f32) + 18.0f32 * s;
	if (len(u.git_branch) > 0) {
		const gc = if (u.git_conflict > 0) git_color(git::state::CONFLICT) else th.accent;
		fill(ren, x, ty + cv.lh / 2.0f32 - 3.0f32 * s, 6.0f32 * s, 6.0f32 * s, gc, 0.9f32);
		x += 12.0f32 * s;
		x += draw_text(u, cv, u.git_branch, x, ty, gc, 1.0f32) + 8.0f32 * s;
		if (u.git_ahead > 0) {
			const t = fmt::asprintf("↑{}", u.git_ahead)!;
			defer free(t);
			x += draw_text(u, cv, t, x, ty, dim, 1.0f32) + 6.0f32 * s;
		};
		if (u.git_behind > 0) {
			const t = fmt::asprintf("↓{}", u.git_behind)!;
			defer free(t);
			x += draw_text(u, cv, t, x, ty, dim, 1.0f32) + 6.0f32 * s;
		};
		if (u.git_conflict > 0) {
			const t = fmt::asprintf("{} conflict{}", u.git_conflict, if (u.git_conflict == 1) "" else "s")!;
			defer free(t);
			x += draw_text(u, cv, t, x, ty, git_color(git::state::CONFLICT), 1.0f32) + 8.0f32 * s;
		};
		if (u.git_staged > 0) {
			const t = fmt::asprintf("{} staged", u.git_staged)!;
			defer free(t);
			x += draw_text(u, cv, t, x, ty, git_color(git::state::ADDED), 1.0f32) + 8.0f32 * s;
		};
		if (u.git_changed > 0) {
			const t = fmt::asprintf("{} changed", u.git_changed)!;
			defer free(t);
			x += draw_text(u, cv, t, x, ty, git_color(git::state::MODIFIED), 1.0f32) + 8.0f32 * s;
		};
		x += 10.0f32 * s;
	};
	if (u.lsp_state != 0) {
		const lbl = if (u.lsp_state == 1) fmt::asprintf("{}…", u.lsp_name)! else strings::dup(u.lsp_name)!;
		defer free(lbl);
		x += draw_text(u, cv, lbl, x, ty, if (u.lsp_state == 1) dim else th.accent, 1.0f32) + 14.0f32 * s;
		if (u.lsp_err > 0) {
			const t = fmt::asprintf("{} {}", u.lsp_err, if (u.lsp_err == 1) "error" else "errors")!;
			defer free(t);
			x += draw_text(u, cv, t, x, ty, theme::rgb { r = 0xe0, g = 0x6c, b = 0x75 }, 1.0f32) + 12.0f32 * s;
		};
		if (u.lsp_warn > 0) {
			const t = fmt::asprintf("{} {}", u.lsp_warn, if (u.lsp_warn == 1) "warning" else "warnings")!;
			defer free(t);
			draw_text(u, cv, t, x, ty, theme::rgb { r = 0xe5, g = 0xc0, b = 0x7b }, 1.0f32);
		};
	};

	let name = name_of_file(u.file_path);
	const tag = u.lang_name;
	const right = fmt::asprintf("{}{}   {}", if (u.modified) "● " else "", name, tag)!;
	defer free(right);
	const rw = text_w(u, cv, right);
	draw_text(u, cv, right, cv.w - rw - 14.0f32 * s, ty, if (u.modified) th.accent else dim, 1.0f32);
};

fn draw_sidebar(u: *ui, cv: *canvas, th: *theme::theme) void = {
	const s = cv.scale;
	const ren = cv.ren;
	const w = u.sb_cur;
	if (w < 2.0f32) {
		return;
	};
	const top = TOOLBAR_H * s;
	const bot = cv.h - STATUS_H * s;
	fill(ren, 0.0, top, w, bot - top, if (th.retro) mix(th.bg, WHITE, if (is_light(th)) 0.5f32 else 0.03f32) else panel_color(th, 0.05f32), panel_alpha(th));
	add_hit(u, action::NONE, 0, 0.0, top, w, bot - top);
	// Divider border: highlighted on hover and while dragging.
	const sx = w - 3.0f32 * s;
	const k = hover_k(u, action::SPLITTER, over(u, sx - 2.0f32 * s, top, 8.0f32 * s, bot - top) || u.dragging);
	fill(ren, w - 1.0f32, top, 1.0f32, bot - top, th.accent, 0.15f32 + 0.5f32 * k);

	const clip = irect { x = 0, y = top: int, w = w: int, h = (bot - top): int };
	sdl_set_render_clip_rect(ren, &clip);

	const dim = mix(th.fg, th.bg, 0.35f32);
	const hh = 36.0f32 * s;
	if (!u.has_tree) {
		const cx = w / 2.0f32;
		const msg = "No project open";
		const tw = text_w(u, cv, msg);
		draw_text(u, cv, msg, cx - tw / 2.0f32, top + 40.0f32 * s, dim, 1.0f32);
		const label = "Open folder";
		const bw = text_w(u, cv, label) + 28.0f32 * s;
		const bh = 32.0f32 * s;
		const bx = cx - bw / 2.0f32;
		const by = top + 80.0f32 * s;
		const hk = hover_k(u, action::OPEN_PROJECT, over(u, bx, by, bw, bh));
		fill(ren, bx, by, bw, bh, th.accent, 0.16f32 + 0.2f32 * hk);
		draw_text(u, cv, label, bx + 14.0f32 * s, by + (bh - cv.lh) / 2.0f32, th.fg, 1.0f32);
		add_hit(u, action::OPEN_PROJECT, 0, bx, by, bw, bh);
		sdl_set_render_clip_rect(ren, null);
		return;
	};

	// Header: Files | Git switch, and the "+ new file" button on the Files side.
	const tabs: [_](str, action, u8) = [
		("Files", action::SB_FILES, 0u8),
		("Git", action::SB_GIT, 1u8),
	];
	let tx = 6.0f32 * s;
	for (let t .. tabs) {
		const on = u.sb_mode == t.2;
		const tw = text_w(u, cv, t.0) + 20.0f32 * s;
		const tk = hover_k(u, t.1, over(u, tx, top, tw, hh));
		if (th.retro) {
			if (on) {
				fill(ren, tx, top + 4.0f32 * s, tw, hh - 4.0f32 * s, mix(th.bg, WHITE, if (is_light(th)) 0.7f32 else 0.08f32), 1.0f32);
				outline(ren, tx, top + 4.0f32 * s, tw, hh - 3.0f32 * s, edge(th), 1.0f32);
			} else if (tk > 0.01f32) {
				lit_box(ren, tx, top + 4.0f32 * s, tw, hh - 8.0f32 * s, th, 0.0f32);
			};
		} else if (tk > 0.01f32 && !on) {
			fill(ren, tx, top, tw, hh, th.fg, 0.06f32 * tk);
		};
		draw_text(u, cv, t.0, tx + 10.0f32 * s, top + (hh - cv.lh) / 2.0f32, if (on) th.accent else th.fg, if (on) 1.0f32 else 0.8f32);
		if (on && !th.retro) {
			fill(ren, tx + 6.0f32 * s, top + hh - 2.0f32 * s, tw - 12.0f32 * s, 2.0f32 * s, th.accent, 1.0f32);
		};
		add_hit(u, t.1, 0, tx, top, tw, hh);
		tx += tw;
	};
	fill(ren, 0.0, top + hh - 1.0f32, w - 3.0f32 * s, 1.0f32, th.fg, 0.1f32);
	if (u.sb_mode == 1) {
		draw_git_panel(u, cv, th, w, top + hh, bot);
		sdl_set_render_clip_rect(ren, null);
		add_hit(u, action::SPLITTER, 0, sx - 2.0f32 * s, top, 8.0f32 * s, bot - top);
		return;
	};
	const pbx = w - 34.0f32 * s;
	const pby = top + 6.0f32 * s;
	const pbs = hh - 12.0f32 * s;
	const pk = hover_k(u, action::NEW_FILE, over(u, pbx, pby, pbs, pbs));
	fill(ren, pbx, pby, pbs, pbs, th.fg, 0.04f32 + 0.1f32 * pk);
	fill(ren, pbx + pbs / 2.0f32 - 5.0f32 * s, pby + pbs / 2.0f32 - 1.0f32 * s, 10.0f32 * s, 2.0f32 * s, th.fg, 0.9f32);
	fill(ren, pbx + pbs / 2.0f32 - 1.0f32 * s, pby + pbs / 2.0f32 - 5.0f32 * s, 2.0f32 * s, 10.0f32 * s, th.fg, 0.9f32);
	add_hit(u, action::NEW_FILE, 0, pbx, pby, pbs, pbs);

	// Tree rows with smooth scrolling.
	const row_h = cv.lh * 1.15f32;
	const list_top = top + hh;
	const list_h = bot - list_top;
	let content = (len(u.tr.entries): f32) * row_h + 10.0f32 * s;
	let max_scroll = content - list_h;
	if (max_scroll < 0.0f32) {
		max_scroll = 0.0f32;
	};
	if (u.tree_scroll > max_scroll) {
		u.tree_scroll = max_scroll;
	};
	if (u.tree_scroll < 0.0f32) {
		u.tree_scroll = 0.0f32;
	};
	u.tree_scroll_cur = anim::approach(u.tree_scroll_cur, u.tree_scroll, 18.0f32, u.dt, 0.3f32);
	if (u.tree_scroll_cur != u.tree_scroll) {
		u.busy = true;
	};

	const list_clip = irect { x = 0, y = list_top: int, w = w: int, h = list_h: int };
	sdl_set_render_clip_rect(ren, &list_clip);

	if (len(u.tr.entries) == 0) {
		draw_text(u, cv, "Folder is empty", 14.0f32 * s, list_top + 8.0f32 * s, dim, 1.0f32);
	};
	for (let i = 0z; i < len(u.tr.entries); i += 1) {
		const y = list_top + (i: f32) * row_h - u.tree_scroll_cur;
		if (y + row_h < list_top || y > bot) {
			continue;
		};
		const e = &u.tr.entries[i];
		const rx = 6.0f32 * s;
		const rw = w - 12.0f32 * s - 3.0f32 * s;
		const is_cur = e.path == u.file_path;
		const is_sel = e.path == u.sel_path;
		const hov = over(u, 0.0, y, w, row_h) && u.my >= list_top && !u.dragging;
		if (th.retro) {
			if (is_sel || is_cur) {
				lit_box(ren, rx, y, rw, row_h, th, 1.0f32);
			} else if (hov) {
				lit_box(ren, rx, y, rw, row_h, th, 0.0f32);
			};
		} else if (is_sel) {
			rrect(u, ren, rx, y, rw, row_h, 6.0f32 * s, th.selection, 0.75f32);
		} else if (hov) {
			rrect(u, ren, rx, y, rw, row_h, 6.0f32 * s, th.fg, 0.07f32);
		};
		if (is_cur && !th.retro) {
			fill(ren, rx, y, rw, row_h, th.accent, 0.14f32);
			fill(ren, rx, y + 4.0f32 * s, 3.0f32 * s, row_h - 8.0f32 * s, th.accent, 0.9f32);
		};
		const ix = 14.0f32 * s + (e.depth: f32) * 14.0f32 * s;
		const cy = y + row_h / 2.0f32;
		if (e.is_dir) {
			arrow(u, ren, ix + 4.0f32 * s, cy, 8.0f32 * s, e.open, th.accent, 0.9f32);
		};
		draw_entry_icon(u, ren, e.name, e.is_dir, e.open, ix + 12.0f32 * s, cy, s);
		let col = th.fg;
		if (e.is_dir) {
			col = mix(th.fg, th.accent, 0.25f32);
		};
		let gst = git::state::CLEAN;
		match (u.repo) {
		case let r: *git::repo =>
			match (git::rel(r, e.path)) {
			case let p: str =>
				gst = git::state_of(r, p, e.is_dir);
			case void => void;
			};
		case null => void;
		};
		let galpha = 0.95f32;
		if (gst == git::state::IGNORED) {
			col = mix(th.fg, th.bg, 0.55f32);
			galpha = 0.7f32;
		} else if (gst != git::state::CLEAN) {
			col = mix(col, git_color(gst), 0.8f32);
		};
		draw_text(u, cv, e.name, ix + 36.0f32 * s, y + (row_h - cv.lh) / 2.0f32, col, galpha);
		if (gst != git::state::CLEAN && gst != git::state::IGNORED) {
			// a letter for files, a dot for folders: what is inside is not one thing
			const tag = if (e.is_dir) "●" else git_letter(gst);
			const tw = text_w(u, cv, tag);
			draw_text(u, cv, tag, rx + rw - tw - 10.0f32 * s, y + (row_h - cv.lh) / 2.0f32, git_color(gst), 0.9f32);
		};
		// Click area clipped to the visible part of the list.
		let hy = y;
		let hh2 = row_h;
		if (hy < list_top) {
			hh2 -= list_top - hy;
			hy = list_top;
		};
		if (hy + hh2 > bot) {
			hh2 = bot - hy;
		};
		if (hh2 > 0.0f32) {
			add_hit(u, action::TREE_ROW, i, 0.0, hy, w - 4.0f32 * s, hh2);
		};
	};
	sdl_set_render_clip_rect(ren, null);

	// The divider border is registered last: it lies above the rows.
	add_hit(u, action::SPLITTER, 0, sx - 2.0f32 * s, top, 8.0f32 * s, bot - top);
};

// How many recent entries the File menu shows.
def MENU_RECENT: size = 8;

fn draw_menu(u: *ui, cv: *canvas, th: *theme::theme) void = {
	if (u.menu == action::NONE || u.menu == action::NOTICES) {
		return;
	};
	const s = cv.scale;
	const ren = cv.ren;
	let items: []item = file_items[..];
	let mx = u.menu_x[0];
	if (u.menu == action::MENU_EDIT) {
		items = edit_items[..];
		mx = u.menu_x[1];
	} else if (u.menu == action::MENU_PROJECT) {
		items = project_items[..];
		mx = u.menu_x[2];
	} else if (u.menu == action::MENU_TREE) {
		items = tree_items[..];
		mx = u.menu_tx;
	};
	// Click outside the menu closes it.
	add_hit(u, action::DISMISS, 0, 0.0, 0.0, cv.w, cv.h);

	let nrec = 0z;
	if (u.menu == action::MENU_FILE) {
		nrec = if (len(u.recent) > MENU_RECENT) MENU_RECENT else len(u.recent);
	};
	const sep = if (nrec > 0) 12.0f32 * s else 0.0f32;
	let w = 0.0f32;
	for (let i = 0z; i < len(items); i += 1) {
		const iw = text_w(u, cv, items[i].label) + text_w(u, cv, items[i].hint) + 70.0f32 * s;
		if (iw > w) {
			w = iw;
		};
	};
	for (let i = 0z; i < nrec; i += 1) {
		const iw = text_w(u, cv, name_of_file(u.recent[i])) + text_w(u, cv, recent_hint(u.recent[i])) + 70.0f32 * s;
		if (iw > w) {
			w = iw;
		};
	};
	if (th.retro) {
		// room for the icon gutter
		w += 20.0f32 * s;
	};
	const ih = 32.0f32 * s;
	let top = TOOLBAR_H * s;
	const h = ((len(items) + nrec): f32) * ih + sep + 12.0f32 * s;
	if (u.menu == action::MENU_TREE) {
		top = u.menu_ty;
		if (top + h > cv.h) {
			top = cv.h - h;
		};
		if (mx + w > cv.w) {
			mx = cv.w - w;
		};
	};
	if (th.retro) {
		fill(ren, mx - 1.0f32, top - 1.0f32, w + 2.0f32, h + 2.0f32, edge(th), 1.0f32);
		fill(ren, mx, top, w, h, mix(th.bg, WHITE, if (is_light(th)) 0.8f32 else 0.06f32), 1.0f32);
		// icon gutter, like the classic menu
		fill(ren, mx, top, 26.0f32 * s, h, mix(th.bg, th.fg, 0.05f32), 1.0f32);
		fill(ren, mx + 26.0f32 * s, top, 1.0f32, h, edge(th), 0.5f32);
	} else {
		fill(ren, mx - 1.0f32, top - 1.0f32, w + 2.0f32, h + 2.0f32, th.accent, 0.3f32);
		fill(ren, mx, top, w, h, panel_color(th, 0.10f32), 1.0f32);
	};
	const dim = mix(th.fg, th.bg, 0.45f32);
	for (let i = 0z; i < len(items); i += 1) {
		const y = top + 6.0f32 * s + (i: f32) * ih;
		const hov = over(u, mx, y, w, ih);
		if (hov && th.retro) {
			lit_box(ren, mx + 2.0f32 * s, y, w - 4.0f32 * s, ih, th, 1.0f32);
		} else if (hov) {
			fill(ren, mx, y, w, ih, th.accent, 0.2f32);
		};
		const ty = y + (ih - cv.lh) / 2.0f32;
		draw_text(u, cv, items[i].label, mx + (if (th.retro) 36.0f32 else 16.0f32) * s, ty, th.fg, 1.0f32);
		const hint = if (items[i].act == action::OPACITY) fmt::asprintf("{}%", u.opacity_pct)! else strings::dup(items[i].hint)!;
		defer free(hint);
		const hw = text_w(u, cv, hint);
		draw_text(u, cv, hint, mx + w - hw - 16.0f32 * s, ty, dim, 1.0f32);
		add_hit(u, items[i].act, 0, mx + 4.0f32 * s, y, w - 8.0f32 * s, ih);
	};
	if (nrec > 0) {
		const sy = top + 6.0f32 * s + (len(items): f32) * ih + sep / 2.0f32;
		fill(ren, mx + 14.0f32 * s, sy, w - 28.0f32 * s, 1.0f32, dim, 0.5f32);
	};
	for (let i = 0z; i < nrec; i += 1) {
		const y = top + 6.0f32 * s + ((len(items) + i): f32) * ih + sep;
		const hov = over(u, mx, y, w, ih);
		if (hov && th.retro) {
			lit_box(ren, mx + 2.0f32 * s, y, w - 4.0f32 * s, ih, th, 1.0f32);
		} else if (hov) {
			fill(ren, mx, y, w, ih, th.accent, 0.2f32);
		};
		const ty = y + (ih - cv.lh) / 2.0f32;
		draw_text(u, cv, name_of_file(u.recent[i]), mx + (if (th.retro) 36.0f32 else 16.0f32) * s, ty, th.fg, 1.0f32);
		const hint = recent_hint(u.recent[i]);
		const hw = text_w(u, cv, hint);
		draw_text(u, cv, hint, mx + w - hw - 16.0f32 * s, ty, dim, 1.0f32);
		add_hit(u, action::OPEN_RECENT, i, mx + 4.0f32 * s, y, w - 8.0f32 * s, ih);
	};
};

// Folder the recent entry lives in, shown dimmed next to its name.
fn recent_hint(path: str) str = paths::basename(paths::dirname(path));

// Tab bar above the editor.
fn draw_tabs(u: *ui, cv: *canvas, th: *theme::theme) void = {
	const s = cv.scale;
	const ren = cv.ren;
	const x0 = u.sb_cur;
	const y0 = TOOLBAR_H * s;
	const h = TAB_H * s;
	const n = len(u.tab_paths);
	if (n == 0) {
		return;
	};
	if (th.retro) {
		vgrad(ren, x0, y0, cv.w - x0, h, bar_top(th), bar_bot(th), 1.0f32);
		fill(ren, x0, y0 + h - 1.0f32, cv.w - x0, 1.0f32, edge(th), 1.0f32);
	} else {
		fill(ren, x0, y0, cv.w - x0, h, panel_color(th, 0.04f32), panel_alpha(th));
	};
	add_hit(u, action::NONE, 0, x0, y0, cv.w - x0, h);

	const plus_w = 34.0f32 * s;
	const avail = cv.w - x0 - plus_w - 8.0f32 * s;
	const pad = 14.0f32 * s;
	const closew = 22.0f32 * s;
	const max_w = 210.0f32 * s;
	let widths: []f32 = alloc([0.0f32...], n)!;
	defer free(widths);
	let total = 0.0f32;
	for (let i = 0z; i < n; i += 1) {
		let w = text_w(u, cv, name_of_file(u.tab_paths[i])) + pad * 2.0f32 + closew;
		if (w > max_w) {
			w = max_w;
		};
		widths[i] = w;
		total += w;
	};
	if (total > avail) {
		const f = avail / total;
		for (let i = 0z; i < n; i += 1) {
			widths[i] *= f;
		};
	};
	const dim = mix(th.fg, th.bg, 0.45f32);
	let x = x0 + 6.0f32 * s;
	const ty0 = y0 + (h - cv.lh) / 2.0f32;
	for (let i = 0z; i < n; i += 1) {
		const w = widths[i];
		const top = y0 + 5.0f32 * s;
		const th_h = h - 5.0f32 * s;
		const active = i == u.tab_active;
		const hov = over(u, x, top, w, th_h);
		if (th.retro) {
			// folder-style tabs: the open one is lifted and joins the page below
			if (active) {
				fill(ren, x, top - 2.0f32 * s, w - 2.0f32 * s, th_h + 2.0f32 * s, mix(th.bg, WHITE, if (is_light(th)) 0.55f32 else 0.04f32), 1.0f32);
				outline(ren, x, top - 2.0f32 * s, w - 2.0f32 * s, th_h + 2.0f32 * s, edge(th), 1.0f32);
				fill(ren, x + 1.0f32, top - 2.0f32 * s + 1.0f32, w - 2.0f32 * s - 2.0f32, 2.0f32 * s, th.accent, 1.0f32);
				fill(ren, x + 1.0f32, y0 + h - 1.0f32, w - 2.0f32 * s - 2.0f32, 1.0f32, mix(th.bg, WHITE, if (is_light(th)) 0.55f32 else 0.04f32), 1.0f32);
			} else {
				vgrad(ren, x, top + 2.0f32 * s, w - 2.0f32 * s, th_h - 2.0f32 * s, mix(th.bg, th.fg, 0.04f32), mix(th.bg, th.fg, 0.14f32), 1.0f32);
				outline(ren, x, top + 2.0f32 * s, w - 2.0f32 * s, th_h - 2.0f32 * s, edge(th), if (hov) 1.0f32 else 0.7f32);
				if (hov) {
					fill(ren, x + 1.0f32, top + 2.0f32 * s + 1.0f32, w - 2.0f32 * s - 2.0f32, 2.0f32 * s, th.accent, 0.8f32);
				};
			};
		} else if (active) {
			rrect(u, ren, x, top, w - 2.0f32 * s, th_h + 8.0f32 * s, 8.0f32 * s, panel_color(th, 0.12f32), 0.97f32);
			fill(ren, x + 8.0f32 * s, y0 + h - 2.0f32 * s, w - 18.0f32 * s, 2.0f32 * s, th.accent, 1.0f32);
		} else if (hov) {
			rrect(u, ren, x, top, w - 2.0f32 * s, th_h, 8.0f32 * s, panel_color(th, 0.08f32), 0.8f32);
		};
		add_hit(u, action::TAB_SELECT, i, x, top, w - 2.0f32 * s, th_h);

		// Name, truncated to fit before the close button.
		let name = strings::dup(name_of_file(u.tab_paths[i]))!;
		defer free(name);
		const room = w - pad - closew - 4.0f32 * s;
		for (text_w(u, cv, name) > room && len(name) > 1) {
			let cut = len(name) - 1;
			for (cut > 0 && (strings::toutf8(name)[cut] & 0xC0) == 0x80) {
				cut -= 1;
			};
			const t = strings::dup(strings::fromutf8_unsafe(strings::toutf8(name)[..cut]))!;
			free(name);
			name = t;
		};
		const col = if (active) th.fg else dim;
		draw_text(u, cv, name, x + pad, ty0, col, 1.0f32);

		// Close button; an unsaved dot is shown instead of the cross until hovered.
		const cx = x + w - closew - 4.0f32 * s;
		const cy = y0 + h / 2.0f32 + 1.0f32 * s;
		const chov = over(u, cx, top, closew + 4.0f32 * s, th_h);
		if (chov && th.retro) {
			// the red close box of old windows
			vgrad(ren, cx, cy - 9.0f32 * s, closew, 18.0f32 * s, theme::rgb { r = 224, g = 129, b = 112 }, theme::rgb { r = 181, g = 58, b = 42 }, 1.0f32);
			outline(ren, cx, cy - 9.0f32 * s, closew, 18.0f32 * s, BLACK, 0.5f32);
		} else if (chov) {
			rrect(u, ren, cx, cy - 9.0f32 * s, closew, 18.0f32 * s, 6.0f32 * s, th.accent, 0.28f32);
		};
		if (u.tab_mod[i] && !hov && !chov) {
			rrect(u, ren, cx + closew / 2.0f32 - 3.5f32 * s, cy - 3.5f32 * s, 7.0f32 * s, 7.0f32 * s, 3.5f32 * s, th.accent, 1.0f32);
		} else if (hov || chov || active) {
			const cw2 = text_w(u, cv, "×");
			draw_text(u, cv, "×", cx + (closew - cw2) / 2.0f32, ty0, if (chov && th.retro) WHITE else if (chov) th.fg else dim, 1.0f32);
		};
		add_hit(u, action::TAB_CLOSE, i, cx, top, closew + 4.0f32 * s, th_h);
		x += w;
	};
	// New tab button.
	const bx = x + 4.0f32 * s;
	const bhov = over(u, bx, y0 + 5.0f32 * s, plus_w, h - 8.0f32 * s);
	if (bhov) {
		rrect(u, ren, bx, y0 + 5.0f32 * s, plus_w, h - 10.0f32 * s, 8.0f32 * s, th.accent, 0.25f32);
	};
	const pw = text_w(u, cv, "+");
	draw_text(u, cv, "+", bx + (plus_w - pw) / 2.0f32, ty0, if (bhov) th.fg else dim, 1.0f32);
	add_hit(u, action::TAB_NEW, 0, bx, y0 + 5.0f32 * s, plus_w, h - 10.0f32 * s);
};

fn draw_toast(u: *ui, cv: *canvas, th: *theme::theme) void = {
	if (u.toast_t <= 0.0f32 || len(u.toast) == 0) {
		return;
	};
	const s = cv.scale;
	const a = anim::smooth(u.toast_t / 0.4f32) * anim::smooth((2.8f32 - u.toast_t) / 0.15f32);
	const tw = text_w(u, cv, u.toast);
	const w = tw + 36.0f32 * s;
	const h = cv.lh + 16.0f32 * s;
	const x = (cv.w - w) / 2.0f32;
	const y = cv.h - STATUS_H * s - h - 18.0f32 * s - (1.0f32 - a) * 8.0f32 * s;
	if (th.retro) {
		// the pale yellow tooltip of old Windows
		fill(cv.ren, x, y - 2.0f32 * s, w, h, theme::rgb { r = 255, g = 255, b = 225 }, a);
		outline(cv.ren, x, y - 2.0f32 * s, w, h, theme::rgb { r = 118, g = 118, b = 118 }, a);
		draw_text(u, cv, u.toast, x + 18.0f32 * s, y - 2.0f32 * s + 8.0f32 * s, theme::rgb { r = 26, g = 26, b = 26 }, a);
		return;
	};
	rrect(u, cv.ren, x, y - 2.0f32 * s, w, h, 12.0f32 * s, panel_color(th, 0.14f32), 0.97f32 * a);
	draw_text(u, cv, u.toast, x + 18.0f32 * s, y - 2.0f32 * s + 8.0f32 * s, th.fg, a);
};

fn dim_window(cv: *canvas, a: f32) void = {
	fill(cv.ren, 0.0, 0.0, cv.w, cv.h, theme::rgb { r = 0, g = 0, b = 0 }, a);
};

fn draw_prompt(u: *ui, cv: *canvas, th: *theme::theme, idle_ms: u64) void = {
	if (!u.prompt) {
		return;
	};
	const s = cv.scale;
	const ren = cv.ren;
	const k = anim::ease_out(u.prompt_k);
	dim_window(cv, 0.38f32 * k);
	// Click on the dimming cancels input, click on the window itself does nothing.
	add_hit(u, action::PROMPT_CANCEL, 0, 0.0, 0.0, cv.w, cv.h);

	// server rows carry a whole command line
	let bw = (if (u.prompt_kind == action::LSP_LIST) 780.0f32 else 580.0f32) * s;
	const hinted = u.list_on && len(u.prompt_hint) > 0;
	const hint_h = if (hinted) cv.lh * 1.3f32 else 0.0f32;
	if (bw > cv.w - 40.0f32 * s) {
		bw = cv.w - 40.0f32 * s;
	};
	const rowh = cv.lh * 1.55f32;
	let rows = 0z;
	if (u.list_on) {
		rows = if (len(u.list_hits) < LIST_ROWS) len(u.list_hits) else LIST_ROWS;
		if (rows == 0) {
			rows = 1;
		};
	};
	const bh = if (u.list_on) 104.0f32 * s + hint_h + (rows: f32) * rowh
		else 70.0f32 * s + cv.lh * 3.4f32;
	const bx = (cv.w - bw) / 2.0f32;
	const by = cv.h * (if (u.list_on) 0.16f32 else 0.28f32) + (1.0f32 - k) * 16.0f32 * s;
	add_hit(u, action::NONE, 0, bx, by, bw, bh);
	if (th.retro) {
		// a window of the old kind: dark edge, blue title bar, red close box
		const tbh = 34.0f32 * s;
		fill(ren, bx - 1.0f32, by - 1.0f32, bw + 2.0f32, bh + 2.0f32, BLACK, 0.6f32 * k);
		fill(ren, bx, by, bw, bh, mix(th.bg, WHITE, if (is_light(th)) 0.6f32 else 0.05f32), k);
		vgrad(ren, bx, by, bw, tbh, chrome_top(th), chrome_bot(th), k);
		fill(ren, bx, by, bw, 1.0f32, WHITE, 0.3f32 * k);
		draw_text(u, cv, u.prompt_title, bx + 14.0f32 * s, by + (tbh - cv.lh) / 2.0f32, chrome_fg(th), k);
		const cbw = 46.0f32 * s;
		const cbx = bx + bw - cbw - 6.0f32 * s;
		const cby = by + 5.0f32 * s;
		const cbh = 22.0f32 * s;
		const chk = hover_k(u, action::PROMPT_CANCEL, over(u, cbx, cby, cbw, cbh));
		vgrad(ren, cbx, cby, cbw, cbh, mix(theme::rgb { r = 224, g = 129, b = 112 }, WHITE, 0.25f32 * chk),
			mix(theme::rgb { r = 181, g = 58, b = 42 }, WHITE, 0.2f32 * chk), k);
		outline(ren, cbx, cby, cbw, cbh, BLACK, 0.55f32 * k);
		const xw = text_w(u, cv, "×");
		draw_text(u, cv, "×", cbx + (cbw - xw) / 2.0f32, cby + (cbh - cv.lh) / 2.0f32, WHITE, k);
		add_hit(u, action::PROMPT_CANCEL, 0, cbx, cby, cbw, cbh);
	} else {
		rrect(u, ren, bx - 1.5f32 * s, by - 1.5f32 * s, bw + 3.0f32 * s, bh + 3.0f32 * s, 15.0f32 * s, th.accent, 0.45f32 * k);
		rrect(u, ren, bx, by, bw, bh, 14.0f32 * s, panel_color(th, 0.08f32), k);
		draw_text(u, cv, u.prompt_title, bx + 22.0f32 * s, by + 14.0f32 * s, th.accent, k);
	};

	const fx = bx + 20.0f32 * s;
	const fy = by + 50.0f32 * s;
	const fw = bw - 40.0f32 * s;
	const fh = 38.0f32 * s;
	if (th.retro) {
		fill(ren, fx, fy, fw, fh, mix(th.bg, WHITE, if (is_light(th)) 0.9f32 else 0.0f32), k);
		outline(ren, fx, fy, fw, fh, edge(th), k);
	} else {
		rrect(u, ren, fx, fy, fw, fh, 9.0f32 * s, mix(th.bg, th.fg, 0.14f32), k);
	};

	const clip = irect { x = (fx + 8.0f32 * s): int, y = fy: int, w = (fw - 16.0f32 * s): int, h = fh: int };
	sdl_set_render_clip_rect(ren, &clip);
	const shown = if (u.prompt_secret) dots(u.prompt_text) else strings::dup(ui_prompt_str(u))!;
	defer free(shown);
	const content = shown;
	const tw = text_w(u, cv, content);
	let shift = 0.0f32;
	const room = fw - 28.0f32 * s;
	if (tw > room) {
		shift = tw - room;
	};
	const tx = fx + 12.0f32 * s - shift;
	const ty = fy + (fh - cv.lh) / 2.0f32;
	draw_text(u, cv, content, tx, ty, th.fg, k);
	const bl = anim::blink_at(idle_ms);
	fill(ren, tx + tw + 1.0f32, ty + 2.0f32 * s, 2.0f32 * s, cv.lh - 4.0f32 * s, th.accent, bl.alpha * k);
	sdl_set_render_clip_rect(ren, null);

	const dim = mix(th.fg, th.bg, 0.4f32);
	if (u.list_on) {
		if (hinted) {
			draw_text(u, cv, u.prompt_hint, bx + 22.0f32 * s, fy + fh + 8.0f32 * s, dim, k);
		};
		draw_list(u, cv, th, bx, fy + fh + 8.0f32 * s + hint_h, bw, rowh, rows, k);
		return;
	};
	draw_text(u, cv, u.prompt_hint, bx + 22.0f32 * s, fy + fh + 10.0f32 * s, dim, k);
	draw_text(u, cv, "Enter — confirm   Esc — cancel", bx + 22.0f32 * s, fy + fh + 10.0f32 * s + cv.lh * 1.25f32, dim, k);
};

// The rows under the field of a list prompt: file name first, its folder dimmed after it.
fn draw_list(u: *ui, cv: *canvas, th: *theme::theme, bx: f32, y0: f32, bw: f32, rowh: f32, rows: size, k: f32) void = {
	const s = cv.scale;
	const dim = mix(th.fg, th.bg, 0.45f32);
	if (len(u.list_hits) == 0) {
		draw_text(u, cv, "No matches", bx + 22.0f32 * s, y0 + (rowh - cv.lh) / 2.0f32, dim, k);
		return;
	};
	const clip = irect { x = bx: int, y = y0: int, w = bw: int, h = (rowh * (rows: f32)): int };
	sdl_set_render_clip_rect(cv.ren, &clip);
	for (let r = 0z; r < rows; r += 1) {
		const at = u.list_top + r;
		if (at >= len(u.list_hits)) {
			break;
		};
		const item = u.list_items[u.list_hits[at]];
		const y = y0 + (r: f32) * rowh;
		const hov = over(u, bx + 8.0f32 * s, y, bw - 16.0f32 * s, rowh);
		if (at == u.list_sel) {
			fill(cv.ren, bx + 8.0f32 * s, y, bw - 16.0f32 * s, rowh, th.accent, 0.28f32 * k);
		} else if (hov) {
			fill(cv.ren, bx + 8.0f32 * s, y, bw - 16.0f32 * s, rowh, th.accent, 0.12f32 * k);
		};
		const ty = y + (rowh - cv.lh) / 2.0f32;
		// search results and server rows are whole lines, not paths
		const plain = u.prompt_kind == action::SEARCH_HIT || u.prompt_kind == action::LSP_LIST;
		const name = if (plain) item else paths::basename(item);
		const nw = draw_text(u, cv, name, bx + 22.0f32 * s, ty, th.fg, k);
		if (!plain && strings::contains(item, "/")) {
			draw_text(u, cv, paths::dirname(item), bx + 22.0f32 * s + nw + 12.0f32 * s, ty, dim, k);
		};
		add_hit(u, action::LIST_ROW, at, bx + 8.0f32 * s, y, bw - 16.0f32 * s, rowh);
	};
	sdl_set_render_clip_rect(cv.ren, null);
};

fn draw_about(u: *ui, cv: *canvas, th: *theme::theme, mascot: nullable *opaque, aspect: f32) void = {
	if (u.about_k <= 0.001f32) {
		return;
	};
	const s = cv.scale;
	const ren = cv.ren;
	const k = anim::ease_out(u.about_k);
	dim_window(cv, 0.45f32 * k);
	if (u.about) {
		add_hit(u, action::CLOSE_ABOUT, 0, 0.0, 0.0, cv.w, cv.h);
	};

	let bw = 800.0f32 * s;
	if (bw > cv.w - 40.0f32 * s) {
		bw = cv.w - 40.0f32 * s;
	};
	const step = cv.lh * 1.35f32;
	const mw = 150.0f32 * s;
	let top_block = 34.0f32 * s + step * 5.5f32 + cv.lh + 12.0f32 * s;
	if (top_block < 24.0f32 * s + mw * aspect + 12.0f32 * s) {
		top_block = 24.0f32 * s + mw * aspect + 12.0f32 * s;
	};
	const bh = top_block + step * 0.85f32 * 8.0f32 + cv.lh * 2.2f32;
	const bx = (cv.w - bw) / 2.0f32;
	const by = (cv.h - bh) / 2.0f32 + (1.0f32 - k) * 20.0f32 * s;
	rrect(u, ren, bx - 1.5f32 * s, by - 1.5f32 * s, bw + 3.0f32 * s, bh + 3.0f32 * s, 19.0f32 * s, th.accent, 0.45f32 * k);
	rrect(u, ren, bx, by, bw, bh, 18.0f32 * s, panel_color(th, 0.08f32), k);

	// Mascot on the left, in the accent color.
	match (mascot) {
	case let t: *opaque =>
		sdl_set_texture_color_mod(t, th.accent.r, th.accent.g, th.accent.b);
		sdl_set_texture_alpha_mod(t, (0.9f32 * k * 255.0f32): u8);
		const dst = frect { x = bx + 26.0f32 * s, y = by + 24.0f32 * s, w = mw, h = mw * aspect };
		sdl_render_texture(ren, t, null, &dst);
	case null => void;
	};

	const tx = bx + 26.0f32 * s + mw + 22.0f32 * s;
	let y = by + 34.0f32 * s;
	const dim = mix(th.fg, th.bg, 0.4f32);
	const title = fmt::asprintf("Leveret {}", VERSION)!;
	defer free(title);
	draw_text(u, cv, title, tx, y, th.accent, k);
	y += step * 1.2f32;
	draw_text(u, cv, "A cozy code editor", tx, y, th.fg, k);
	y += step;
	draw_text(u, cv, "for everyday coding", tx, y, th.fg, k);
	y += step * 1.3f32;
	draw_text(u, cv, "Written in Hare 0.26", tx, y, dim, k);
	y += step;
	draw_text(u, cv, "SDL3 · SDL3_ttf", tx, y, dim, k);

	y = by + top_block;
	fill(ren, bx + 26.0f32 * s, y - 8.0f32 * s, bw - 52.0f32 * s, 1.0f32, th.fg, 0.15f32 * k);
	const keys: [_]str = [
		"Ctrl+N", "new file",
		"Ctrl+O", "open",
		"Ctrl+S", "save",
		"Ctrl+Shift+S", "save as",
		"Ctrl+B", "project panel",
		"F2", "rename",
		"Ctrl+F", "find",
		"Ctrl+H", "replace",
		"Ctrl+G", "go to line",
		"Ctrl+/", "comment",
		"Ctrl+D", "duplicate",
		"Alt+Up/Down", "move line",
		"Ctrl+T / W", "new / close tab",
		"Ctrl+Shift+G", "code graph",
		"Ctrl+= / -", "text zoom",
		"Ctrl+Z / Y", "undo, redo",
	];
	for (let i = 0z; i < 16; i += 1) {
		const col = i / 8;
		const row = i % 8;
		const cx = bx + 26.0f32 * s + (col: f32) * 380.0f32 * s;
		const cy = y + (row: f32) * step * 0.85f32;
		draw_text(u, cv, keys[i * 2], cx, cy, th.accent, 0.95f32 * k);
		draw_text(u, cv, keys[i * 2 + 1], cx + 178.0f32 * s, cy, th.fg, 0.9f32 * k);
	};
	const bye = "Esc or click to close";
	const bwid = text_w(u, cv, bye);
	draw_text(u, cv, bye, bx + (bw - bwid) / 2.0f32, by + bh - cv.lh - 12.0f32 * s, dim, k);
};

// ---- find bar ----

fn ui_open_find(u: *ui, initial: []u8) void = {
	u.find = true;
	u.menu = action::NONE;
	u.focus_repl = false;
	if (len(initial) > 0) {
		delete(u.find_text[..]);
		append(u.find_text, initial...)!;
	};
};

fn ui_open_replace(u: *ui, initial: []u8) void = {
	ui_open_find(u, initial);
	u.find_replace = true;
	u.focus_repl = len(u.find_text) > 0;
};

fn ui_close_find(u: *ui) void = {
	u.find = false;
};

fn find_active(u: *ui) []u8 = if (u.focus_repl && u.find_replace) u.repl_text else u.find_text;

fn ui_find_backspace(u: *ui) void = {
	let t = find_active(u);
	let n = len(t);
	if (n == 0) {
		return;
	};
	n -= 1;
	for (n > 0 && (t[n] & 0xC0) == 0x80) {
		n -= 1;
	};
	delete(t[n..]);
	if (u.focus_repl && u.find_replace) {
		u.repl_text = t;
	} else {
		u.find_text = t;
	};
};

fn ui_find_insert(u: *ui, s: []u8) void = {
	let t = find_active(u);
	for (let i = 0z; i < len(s); i += 1) {
		if (s[i] != 10 && s[i] != 13) {
			append(t, s[i])!;
		};
	};
	if (u.focus_repl && u.find_replace) {
		u.repl_text = t;
	} else {
		u.find_text = t;
	};
};

// Mouse cursor shape for the current mouse position (CURSOR_* from sdl.ha).
fn ui_cursor_kind(u: *ui) u32 = {
	if (u.dragging) {
		return CURSOR_EW_RESIZE;
	};
	match (hit_at(u, u.mx, u.my)) {
	case let i: size =>
		switch (u.hits[i].act) {
		case action::SPLITTER =>
			return CURSOR_EW_RESIZE;
		case action::FOCUS_FIND, action::FOCUS_REPLACE =>
			return CURSOR_TEXT;
		case action::NONE, action::DISMISS, action::PROMPT_CANCEL, action::CLOSE_ABOUT =>
			return CURSOR_DEFAULT;
		case =>
			return CURSOR_POINTER;
		};
	case void =>
		if (ui_modal(u)) {
			return CURSOR_DEFAULT;
		};
		return CURSOR_TEXT;
	};
};

// Small solid triangle pointing up or down inside a button.
fn tri(u: *ui, ren: *opaque, cx: f32, cy: f32, s: f32, up: bool, col: theme::rgb, a: f32) void = {
	delete(u.verts[..]);
	if (up) {
		push_vertex(u, cx - s / 2.0f32, cy + s / 4.0f32, col, a);
		push_vertex(u, cx + s / 2.0f32, cy + s / 4.0f32, col, a);
		push_vertex(u, cx, cy - s / 2.0f32 + s / 4.0f32, col, a);
	} else {
		push_vertex(u, cx - s / 2.0f32, cy - s / 4.0f32, col, a);
		push_vertex(u, cx + s / 2.0f32, cy - s / 4.0f32, col, a);
		push_vertex(u, cx, cy + s / 2.0f32 - s / 4.0f32, col, a);
	};
	const idx: [3]int = [0, 1, 2];
	sdl_render_geometry(ren, null, &u.verts[0], 3, &idx[0], 3);
};

fn find_button(u: *ui, cv: *canvas, th: *theme::theme, act: action, x: f32, y: f32, sz: f32, k: f32) void = {
	const s = cv.scale;
	const hk = hover_k(u, act, over(u, x, y, sz, sz));
	rrect(u, cv.ren, x, y, sz, sz, 7.0f32 * s, th.accent, (0.06f32 + 0.24f32 * hk) * k);
	const cx = x + sz / 2.0f32;
	const cy = y + sz / 2.0f32;
	if (act == action::FIND_PREV) {
		tri(u, cv.ren, cx, cy, 9.0f32 * s, true, th.fg, 0.9f32 * k);
	} else if (act == action::FIND_NEXT) {
		tri(u, cv.ren, cx, cy, 9.0f32 * s, false, th.fg, 0.9f32 * k);
	} else {
		const tw = text_w(u, cv, "×");
		draw_text(u, cv, "×", cx - tw / 2.0f32, y + (sz - cv.lh) / 2.0f32, th.fg, 0.9f32 * k);
	};
	add_hit(u, act, 0, x, y, sz, sz);
};

// A single-line input field of the find bar.
fn draw_field(
	u: *ui, cv: *canvas, th: *theme::theme, text: []u8, hint: str,
	fx: f32, fy: f32, fw: f32, fh: f32, focused: bool, act: action, k: f32, idle_ms: u64,
) void = {
	const s = cv.scale;
	const ren = cv.ren;
	if (focused) {
		rrect(u, ren, fx - 1.0f32 * s, fy - 1.0f32 * s, fw + 2.0f32 * s, fh + 2.0f32 * s, 9.0f32 * s, th.accent, 0.55f32 * k);
	};
	if (th.retro) {
		fill(ren, fx, fy, fw, fh, mix(th.bg, WHITE, if (is_light(th)) 0.9f32 else 0.0f32), k);
		outline(ren, fx, fy, fw, fh, if (focused) th.accent else edge(th), k);
	} else {
		rrect(u, ren, fx, fy, fw, fh, 8.0f32 * s, mix(th.bg, th.fg, 0.14f32), k);
	};
	add_hit(u, act, 0, fx, fy, fw, fh);
	const clip = irect { x = (fx + 6.0f32 * s): int, y = fy: int, w = (fw - 12.0f32 * s): int, h = fh: int };
	sdl_set_render_clip_rect(ren, &clip);
	const query = match (strings::fromutf8(text)) {
	case let q: str =>
		yield q;
	case =>
		yield "";
	};
	const tw = text_w(u, cv, query);
	let shift = 0.0f32;
	const room = fw - 26.0f32 * s;
	if (tw > room) {
		shift = tw - room;
	};
	const tx = fx + 10.0f32 * s - shift;
	const ty = fy + (fh - cv.lh) / 2.0f32;
	if (len(query) == 0) {
		draw_text(u, cv, hint, tx, ty, mix(th.fg, th.bg, 0.5f32), k);
	} else {
		draw_text(u, cv, query, tx, ty, th.fg, k);
	};
	if (focused) {
		const bl = anim::blink_at(idle_ms);
		fill(ren, tx + tw + 1.0f32, ty + 2.0f32 * s, 2.0f32 * s, cv.lh - 4.0f32 * s, th.accent, bl.alpha * k);
	};
	sdl_set_render_clip_rect(ren, null);
};

// A small text button of the replace row.
fn text_button(u: *ui, cv: *canvas, th: *theme::theme, label: str, act: action, x: f32, y: f32, w: f32, h: f32, k: f32) void = {
	const s = cv.scale;
	const hk = hover_k(u, act, over(u, x, y, w, h));
	rrect(u, cv.ren, x, y, w, h, 7.0f32 * s, th.accent, (0.10f32 + 0.26f32 * hk) * k);
	const tw = text_w(u, cv, label);
	draw_text(u, cv, label, x + (w - tw) / 2.0f32, y + (h - cv.lh) / 2.0f32, th.fg, 0.95f32 * k);
	add_hit(u, act, 0, x, y, w, h);
};

fn draw_find(u: *ui, cv: *canvas, th: *theme::theme, idle_ms: u64) void = {
	if (u.find_k <= 0.001f32) {
		return;
	};
	const s = cv.scale;
	const ren = cv.ren;
	const k = anim::ease_out(u.find_k);
	let w = 470.0f32 * s;
	if (u.find_replace) {
		w = 560.0f32 * s;
	};
	if (w > u.ed_w - 24.0f32 * s) {
		w = u.ed_w - 24.0f32 * s;
	};
	const rh = 46.0f32 * s;
	let h = rh;
	if (u.find_replace) {
		h += 40.0f32 * s;
	};
	const x = u.ed_x + u.ed_w - w - 14.0f32 * s;
	const y = u.ed_y + 10.0f32 * s - (1.0f32 - k) * 14.0f32 * s;
	rrect(u, ren, x - 1.0f32 * s, y - 1.0f32 * s, w + 2.0f32 * s, h + 2.0f32 * s, 13.0f32 * s, th.accent, 0.4f32 * k);
	rrect(u, ren, x, y, w, h, 12.0f32 * s, panel_color(th, 0.10f32), 0.98f32 * k);
	add_hit(u, action::NONE, 0, x, y, w, h);

	const bsz = 30.0f32 * s;
	const gap = 4.0f32 * s;
	const by = y + (rh - bsz) / 2.0f32;
	let bx = x + w - 10.0f32 * s - bsz;
	find_button(u, cv, th, action::FIND_CLOSE, bx, by, bsz, k);
	bx -= bsz + gap;
	find_button(u, cv, th, action::FIND_NEXT, bx, by, bsz, k);
	bx -= bsz + gap;
	find_button(u, cv, th, action::FIND_PREV, bx, by, bsz, k);

	// Match counter.
	let ccol = mix(th.fg, th.bg, 0.35f32);
	const counter_buf = if (len(u.find_text) == 0) strings::dup("")! else if (u.find_total == 0)
		strings::dup("No results")! else fmt::asprintf("{}/{}", u.find_index, u.find_total)!;
	defer free(counter_buf);
	const counter: str = counter_buf;
	if (len(u.find_text) > 0 && u.find_total == 0) {
		ccol = theme::rgb { r = 243, g = 139, b = 168 };
	};
	const cw2 = text_w(u, cv, counter);
	const cx2 = bx - 10.0f32 * s - cw2;
	draw_text(u, cv, counter, cx2, y + (rh - cv.lh) / 2.0f32, ccol, k);

	// Toggle for the replace row: a small triangle at the left edge.
	const tgx = x + 8.0f32 * s;
	const tgsz = 22.0f32 * s;
	const tghk = hover_k(u, action::FIND_TOGGLE, over(u, tgx, y + (rh - tgsz) / 2.0f32, tgsz, tgsz));
	rrect(u, ren, tgx, y + (rh - tgsz) / 2.0f32, tgsz, tgsz, 6.0f32 * s, th.accent, 0.20f32 * tghk * k);
	tri(u, ren, tgx + tgsz / 2.0f32, y + rh / 2.0f32, 9.0f32 * s, u.find_replace, th.fg, 0.8f32 * k);
	add_hit(u, action::FIND_TOGGLE, 0, tgx, y + (rh - tgsz) / 2.0f32, tgsz, tgsz);

	// Find field.
	const fx = tgx + tgsz + 6.0f32 * s;
	const fy = y + 6.0f32 * s;
	const fw = cx2 - 10.0f32 * s - fx;
	const fh = rh - 12.0f32 * s;
	draw_field(u, cv, th, u.find_text, "Find", fx, fy, fw, fh, !(u.focus_repl && u.find_replace),
		action::FOCUS_FIND, k, idle_ms);

	// Replace row.
	if (u.find_replace) {
		const ry = y + rh - 2.0f32 * s;
		const all_w = text_w(u, cv, "All") + 28.0f32 * s;
		const one_w = text_w(u, cv, "Replace") + 28.0f32 * s;
		const all_x = x + w - 10.0f32 * s - all_w;
		const one_x = all_x - gap - one_w;
		draw_field(u, cv, th, u.repl_text, "Replace", fx, ry, one_x - 8.0f32 * s - fx, fh,
			u.focus_repl, action::FOCUS_REPLACE, k, idle_ms);
		text_button(u, cv, th, "Replace", action::REPLACE_ONE, one_x, ry, one_w, fh, k);
		text_button(u, cv, th, "All", action::REPLACE_ALL, all_x, ry, all_w, fh, k);
	};
};

// Draws all panels over the editor.
fn ui_draw(
	u: *ui,
	cv: *canvas,
	th: *theme::theme,
	mascot: nullable *opaque,
	aspect: f32,
	idle_ms: u64,
) bool = {
	u.retro = th.retro;
	draw_sidebar(u, cv, th);
	draw_toolbar(u, cv, th);
	draw_tabs(u, cv, th);
	draw_status(u, cv, th);
	draw_find(u, cv, th, idle_ms);
	draw_menu(u, cv, th);
	draw_notices(u, cv, th);
	draw_cards(u, cv, th);
	draw_toast(u, cv, th);
	draw_prompt(u, cv, th, idle_ms);
	draw_about(u, cv, th, mascot, aspect);
	return u.busy;
};
