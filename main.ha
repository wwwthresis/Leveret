use charset;
use builder;
use buffer;
use config;
use editor;
use fmt;
use git;
use fs;
use os;
use bytes;
use paths;
use pet;
use search;
use term;
use project;
use theme;
use mood;
use session;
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
		const text = editor::normalize_eol(ed, p[0..n]);
		defer free(text);
		editor::insert_text(ed, text);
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

// Editor text size; the config file can change it.
let font_pt: f32 = 22.0;
def GRAPH_PT: f32 = 15.0;
def ZOOM_STEP: f32 = 2.0;
def ZOOM_MIN: f32 = 10.0;
def ZOOM_MAX: f32 = 64.0;

// One open tab. Path is full or "" (untitled), owned.
// Past this size the background helpers (language server, git marks, crash backups) are left
// out: each of them wants a copy of the whole text after every edit.
def HUGE_FILE: size = 8 * 1024 * 1024;

fn huge(d: *doc) bool = d.pic != null || d.ed.buf.length > HUGE_FILE;

type doc = struct {
	ed: editor::editor,
	path: str,
	// The file as we last saw it on disk.
	disk: stamp,
	// The file changed on disk while we had unsaved edits.
	stale: bool,
	// Saving over a changed file was already refused once.
	overwrite_armed: bool,
	// Edit counter at the last backup write, valid while `backed` is set.
	backup_serial: u64,
	backed: bool,
	// Set for picture files: the tab shows the image and the editor stays empty.
	pic: nullable *picview,
};

fn new_doc(e: editor::editor, path: str) doc = doc {
	ed = e,
	path = if (len(path) == 0) "" else strings::dup(path)!,
	disk = stamp_of(path),
	stale = false,
	overwrite_armed = false,
	backup_serial = 0,
	backed = false,
	pic = if (is_image(path)) pic_new(path) else null,
};

// Hare has no closures, so action handlers receive *app.
type app = struct {
	pet: petui,
	tr: trustui,
	act: activityui,
	docs: []doc,
	active: size,
	// Tab whose close was already requested once with unsaved changes (or len(docs)).
	close_armed: size,
	// Project root or "".
	root: str,
	// What the dialog is about (rename): the source path. Owned by app.
	target: str,
	// Title of the open delete question; the dialog only points at it.
	del_title: str,
	grave: grave,
	// rendered view of markdown and friends, one per side of the split
	pv: [2]pvpane,
	pvf: pvfonts,
	// What the project-wide replace looks for and puts instead, kept between its dialogs.
	rfind: str,
	rwith: str,
	th: theme::theme,
	// Theme in use when the chooser opened, to put it back on cancel. Owned; "" when closed.
	theme_was: str,
	// Lines found by the last project search; the list dialog shows them in the same order.
	found: []project::hit,
	v: view,
	u: ui,
	win: *opaque,
	ren: *opaque,
	font: *opaque,
	// Editor text font (zoomable); the interface keeps `font`.
	efont: *opaque,
	ed_pt: f32,
	// Indent unit from the config file ("" = language default).
	cfg_indent: str,
	// Recently opened files and folders, newest first.
	recent: []str,
	greet: greet,
	term: tpanel,
	bp: bpanel,
	feed: builder::run,
	feed_url: str,
	// folders allowed to run build commands, one per line
	trusted: str,
	feed_next: u64,
	l: lstate,
	g: gstate,
	// editor area height and bottom edge of the last frame, for dragging the panel's top edge
	term_area_h: f32,
	term_area_bottom: f32,
	fontpath: str,
	// Font of the interface; the retro look swaps in a sans one.
	upath: str,
	retro_fonts: bool,
	scale: f32,
	running: bool,
	quit_armed: bool,
	last_input: u64,
	// Editor canvas of the last frame (for mouse hit-testing).
	ecv: canvas,
	// The whole editor area; with a split `ecv` is the half that has the focus.
	earea: canvas,
	// Split editor: a.v and a.active are always the focused pane, the other one lives here.
	split: bool,
	// share of the width the left pane takes, and whether the divider is being dragged
	split_at: f32,
	split_drag: bool,
	v2: view,
	other: size,
	// The focused pane is the right one.
	right: bool,
	dragging_text: bool,
	cursors: [12]nullable *opaque,
	cursor_kind: u32,
	// What the match counter was computed for.
	fs_serial: u64,
	fs_cur: size,
	fs_anchor: size,
	fs_sig: size,
	gv: gview,
};

fn set_str(dst: *str, value: str) void = {
	if (len(*dst) > 0) {
		free(*dst);
	};
	*dst = strings::dup(value)!;
};

fn set_path(a: *app, p: str) void = {
	set_str(&cur(a).path, p);
	cur(a).disk = stamp_of(p);
	match (cur(a).pic) {
	case let pv: *picview =>
		pic_free(pv);
		cur(a).pic = null;
	case null => void;
	};
	if (is_image(p)) {
		cur(a).pic = pic_new(p);
	};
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
		close_font(a.efont);
		a.efont = nf;
		a.ed_pt = p;
		const k = (ttf_get_font_line_skip(nf): f32) / old;
		a.v.scroll_y *= k;
		a.v.target_y *= k;
		a.v.vel_y *= k;
		a.v.scroll_x *= k;
		a.v.target_x *= k;
		a.v2.scroll_y *= k;
		a.v2.target_y *= k;
		a.v2.vel_y *= k;
		a.v2.scroll_x *= k;
		a.v2.target_x *= k;
		invalidate_views(a);
		const msg = fmt::asprintf("Text size {}%", ((p / font_pt * 100.0f32 + 0.5f32): int))!;
		defer free(msg);
		say(a, msg);
	case null =>
		say(a, "Could not change the text size");
	};
};

fn zoom_by(a: *app, d: f32) void = zoom_to(a, a.ed_pt + d);

fn cur(a: *app) *doc = &a.docs[a.active];

fn any_modified(a: *app) bool = {
	for (let i = 0z; i < len(a.docs); i += 1) {
		if (a.docs[i].ed.modified) {
			return true;
		};
	};
	return false;
};

// Index of the tab with this path, or len(docs).
fn find_doc(a: *app, path: str) size = {
	for (let i = 0z; i < len(a.docs); i += 1) {
		if (a.docs[i].path == path) {
			return i;
		};
	};
	return len(a.docs);
};

// Makes tab i the current one.
// The interface font follows the look: sans for retro, the editor's own font otherwise.
fn set_ui_font(a: *app, retro: bool) void = {
	a.retro_fonts = retro;
	let path = a.fontpath;
	if (retro) {
		match (find_ui_font()) {
		case let p: str =>
			path = p;
		case void => void;
		};
	};
	if (path == a.upath) {
		return;
	};
	match (open_font(path, font_pt * a.scale)) {
	case let nf: *opaque =>
		close_font(a.font);
		a.font = nf;
		a.upath = path;
		ui_flush(&a.u);
		invalidate_views(a);
	case null => void;
	};
};

fn invalidate_views(a: *app) void = {
	view_invalidate(&a.v);
	view_invalidate(&a.v2);
	for (let i = 0z; i < len(a.pv); i += 1) {
		a.pv[i].built = false;
	};
};

// ---- split editor ----

// Two panes show the editor area side by side; clicking a pane (or F6) moves the focus, and
// tabs then change what the focused pane shows.
fn split_live(a: *app) bool = a.split && !a.gv.active && a.other < len(a.docs);

fn pane_canvas(a: *app, right: bool) canvas = {
	let c = a.earea;
	const gap = 2.0f32 * a.scale;
	const left = (a.earea.w - gap) * a.split_at;
	c.w = left;
	if (right) {
		c.ox = a.earea.ox + left + gap;
		c.w = a.earea.w - gap - left;
	};
	return c;
};

def SPLIT_MIN: f32 = 0.2;

fn divider_x(a: *app) f32 = a.earea.ox + pane_canvas(a, false).w;

// The grip reaches into the right pane, so the left one keeps its scrollbar.
fn over_divider(a: *app, x: f32, y: f32) bool = {
	if (!split_live(a) || ui_modal(&a.u) || a.u.menu != action::NONE) {
		return false;
	};
	const mid = divider_x(a);
	return x >= mid - 1.0f32 && x < mid + 8.0f32 * a.scale && y >= a.earea.oy && y < a.earea.oy + a.earea.h;
};

fn split_move(a: *app, x: f32) void = {
	const k = (x - a.earea.ox) / a.earea.w;
	a.split_at = if (k < SPLIT_MIN) SPLIT_MIN else if (k > 1.0f32 - SPLIT_MIN) 1.0f32 - SPLIT_MIN else k;
};

// Gives the focus to the other pane: views and documents trade places so the rest of the
// editor keeps working on a.v / a.active.
fn swap_panes(a: *app) void = {
	const t = a.v;
	a.v = a.v2;
	a.v2 = t;
	// only the focused view carries the mascot
	a.v.mascot = a.v2.mascot;
	a.v.mascot_aspect = a.v2.mascot_aspect;
	a.v.mascot_k = a.v2.mascot_k;
	a.v2.mascot = null;
	const d = a.active;
	a.active = a.other;
	a.other = d;
	a.right = !a.right;
	a.close_armed = len(a.docs);
	a.quit_armed = false;
	lsp_comp_close(a);
	lsp_hover_clear(a);
	a.u.file_path = cur(a).path;
	if (len(cur(a).path) > 0) {
		ui_select(&a.u, cur(a).path);
	};
	if (split_live(a)) {
		a.ecv = pane_canvas(a, a.right);
	};
};

fn split_toggle(a: *app) void = {
	if (a.gv.active) {
		return;
	};
	if (a.split) {
		a.split = false;
		if (a.right) {
			a.right = false;
			pv_keep_right(a);
		};
		view_invalidate(&a.v2);
		say(a, "Split closed");
		return;
	};
	// the new pane starts on the same file and takes the focus
	a.split = true;
	a.other = a.active;
	a.right = false;
	a.pv[1].on = false;
	view_reset(&a.v2);
	view_set_lang(&a.v2, cur(a).path);
	swap_panes(a);
};

// The split closed while the right pane had the focus: its preview moves to the only pane.
fn pv_keep_right(a: *app) void = {
	const t = a.pv[0];
	a.pv[0] = a.pv[1];
	a.pv[1] = t;
	a.pv[1].on = false;
};

// The pointer is on the scrollbar or the minimap of either pane (they are not text).
fn over_bars(a: *app) bool = {
	if (ui_modal(&a.u) || cur(a).pic != null) {
		return false;
	};
	if (a.v.drag != 0 || (!previewing(a) && bars_hit(&a.v, &a.ecv, a.u.mx, a.u.my) != 0)) {
		return true;
	};
	if (split_live(a)) {
		const ocv = pane_canvas(a, !a.right);
		return !pv_shows(a, 1 - pv_side(a), &a.docs[a.other])
			&& bars_hit(&a.v2, &ocv, a.u.mx, a.u.my) != 0;
	};
	return false;
};

// A click or the wheel at x belongs to the pane not in focus.
fn in_other_pane(a: *app, x: f32) bool = {
	if (!split_live(a)) {
		return false;
	};
	return (x >= divider_x(a)) != a.right;
};

fn switch_tab(a: *app, i: size) void = {
	if (i >= len(a.docs)) {
		return;
	};
	a.active = i;
	if (a.gv.active) {
		graph_leave(a);
	};
	a.close_armed = len(a.docs);
	a.quit_armed = false;
	lsp_comp_close(a);
	lsp_hover_clear(a);
	view_reset(&a.v);
	a.u.file_path = cur(a).path;
	view_set_lang(&a.v, cur(a).path);
	if (len(cur(a).path) > 0) {
		ui_select(&a.u, cur(a).path);
	};
};

// Opens a document in a new tab.
fn open_doc(a: *app, e: editor::editor, path: str) void = {
	const d = cur(a);
	if (len(d.path) == 0 && !d.ed.modified && d.ed.buf.length == 0) {
		editor::finish(&d.ed);
		d.ed = e;
		set_path(a, path);
		view_reset(&a.v);
		a.quit_armed = false;
		return;
	};
	append(a.docs, new_doc(e, path))!;
	switch_tab(a, len(a.docs) - 1);
};

fn new_tab(a: *app) void = {
	append(a.docs, new_doc(editor::new(buffer::new()), ""))!;
	switch_tab(a, len(a.docs) - 1);
};

// Closes tab i.
fn close_tab(a: *app, i: size) void = {
	if (i >= len(a.docs)) {
		return;
	};
	if (a.docs[i].ed.modified && a.close_armed != i) {
		a.close_armed = i;
		say(a, "Unsaved changes: close again to discard them");
		return;
	};
	lsp_closed(a, a.docs[i].path);
	git_closed(a, a.docs[i].path);
	editor::finish(&a.docs[i].ed);
	match (a.docs[i].pic) {
	case let pv: *picview =>
		pic_free(pv);
	case null => void;
	};
	if (len(a.docs[i].path) > 0) {
		session::backup_remove(a.docs[i].path);
		free(a.docs[i].path);
	};
	delete(a.docs[i]);
	if (a.split) {
		if (a.other == i) {
			if (a.right) pv_keep_right(a);
			a.split = false;
			a.right = false;
		} else if (a.other > i) {
			a.other -= 1;
		};
	};
	if (len(a.docs) == 0) {
		append(a.docs, new_doc(editor::new(buffer::new()), ""))!;
	};
	if (a.active > i || a.active >= len(a.docs)) {
		a.active -= 1;
	};
	switch_tab(a, a.active);
};

fn next_tab(a: *app, step_back: bool) void = {
	const n = len(a.docs);
	if (n < 2) {
		return;
	};
	if (step_back) {
		switch_tab(a, (a.active + n - 1) % n);
	} else {
		switch_tab(a, (a.active + 1) % n);
	};
};

// Updates tab paths after a rename of from -> to (a file, or a folder containing files).
fn retarget_paths(a: *app, from: str, to: str) void = {
	for (let i = 0z; i < len(a.docs); i += 1) {
		const p = a.docs[i].path;
		if (p == from) {
			free(p);
			a.docs[i].path = strings::dup(to)!;
		} else if (strings::hasprefix(p, from) && strings::hasprefix(strings::trimprefix(p, from), "/")) {
			const moved = strings::concat(to, strings::trimprefix(p, from))!;
			free(p);
			a.docs[i].path = moved;
		};
	};
	a.u.file_path = cur(a).path;
	view_set_lang(&a.v, cur(a).path);
};

// Opens a file in a tab (switching to it if it is already open).
fn load_document(a: *app, path: str) bool = {
	const existing = find_doc(a, path);
	if (existing < len(a.docs)) {
		switch_tab(a, existing);
		return true;
	};
	match (open_editor(path)) {
	case let e: editor::editor =>
		open_doc(a, e, path);
		ui_select(&a.u, path);
		note_recent(a, path);
		recover_backup(a, find_doc(a, path));
		return true;
	case void =>
		say(a, "Could not open the file");
		return false;
	};
};

// A folder dropped on the window becomes the project, a file opens in a tab.
fn drop_path(a: *app, path: str) void = {
	match (os::stat(path)) {
	case let st: fs::filestat =>
		if (fs::isdir(st.mode)) {
			open_project(a, path);
		} else {
			load_document(a, path);
		};
	case fs::error =>
		say(a, "Could not open the dropped item");
	};
};

// Writes the open tabs and the project so the next start without arguments can pick them up.
fn save_session(a: *app) void = {
	let files: []session::entry = [];
	defer free(files);
	let active = 0z;
	for (let i = 0z; i < len(a.docs); i += 1) {
		const d = &a.docs[i];
		if (len(d.path) == 0) {
			continue;
		};
		if (i == a.active) {
			active = len(files);
		};
		append(files, session::entry {
			path = d.path,
			line = buffer::line_of(&d.ed.buf, d.ed.cur),
		})!;
	};
	if (len(files) == 0 && len(a.root) == 0) {
		return;
	};
	session::save(a.root, files, active);
};

// Reopens what save_session recorded; files that are gone are skipped.
fn restore_session(a: *app) void = {
	let s = session::load();
	defer session::finish(&s);
	if (len(s.root) > 0) {
		match (os::stat(s.root)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode)) {
				set_str(&a.root, s.root);
				ui_set_project(&a.u, a.root);
			};
		case fs::error => void;
		};
	};
	let opened: []size = [];
	defer free(opened);
	for (let i = 0z; i < len(s.files); i += 1) {
		const f = s.files[i];
		if (!load_document(a, f.path)) {
			continue;
		};
		// loading may reuse the empty first tab instead of adding one
		const idx = find_doc(a, f.path);
		if (idx < len(a.docs)) {
			editor::goto_line(&a.docs[idx].ed, f.line + 1);
			append(opened, idx)!;
		};
	};
	if (s.active < len(opened)) {
		switch_tab(a, opened[s.active]);
	};
};

fn external_terminal(a: *app) void = {
	let dir = a.root;
	if (len(dir) == 0 && len(cur(a).path) > 0) {
		dir = paths::dirname(cur(a).path);
	};
	if (len(dir) == 0) {
		match (os::getenv("HOME")) {
		case let h: str =>
			dir = h;
		case void => void;
		};
	};
	match (open_external_terminal(dir)) {
	case let name: str =>
		say(a, name);
	case void =>
		say(a, "No terminal emulator found (set $TERMINAL)");
	};
};

// Picks an entry of the File menu's recent list.
fn open_recent(a: *app, i: size) void = {
	if (i >= len(a.recent)) {
		return;
	};
	// the list is reordered while opening, so keep our own copy of the path
	const path = strings::dup(a.recent[i])!;
	defer free(path);
	drop_path(a, path);
};

// Remembers a path for the recent list.
fn note_recent(a: *app, path: str) void = {
	if (len(path) == 0) {
		return;
	};
	session::recent_add(&a.recent, path);
	session::recent_save(a.recent);
};

fn open_project(a: *app, dir: str) void = {
	note_recent(a, dir);
	set_str(&a.root, dir);
	ui_set_project(&a.u, a.root);
	const m = fmt::asprintf("Project: {}", paths::basename(dir))!;
	defer free(m);
	say(a, m);
};

// Expands all folders in the tree from the root to dir so the new item is visible.
fn reveal(a: *app, dir: str) void = {
	if (!a.u.has_tree || !strings::hasprefix(dir, a.root)) {
		return;
	};
	let cur = dir;
	for (len(cur) > len(a.root) && cur != "/" && cur != ".") {
		tree::expand(&a.u.tr, cur);
		cur = paths::dirname(cur);
	};
};

// Folder where the new item is created: the selected folder, the selected file's folder, the root
// or cwd (string is allocated).
fn base_dir(a: *app) str = {
	if (len(a.u.sel_path) > 0) {
		match (os::stat(a.u.sel_path)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode)) {
				return strings::dup(a.u.sel_path)!;
			};
			return strings::dup(paths::dirname(a.u.sel_path))!;
		case fs::error => void;
		};
	};
	if (len(a.root) > 0) {
		return strings::dup(a.root)!;
	};
	return strings::dup(os::getcwd())!;
};

// Path to show in the dialog: relative to the project root if inside it (string is allocated).
fn rel_path(root: str, full: str) str = {
	if (len(root) > 0) {
		if (full == root) {
			return strings::dup("")!;
		};
		const pre = strings::concat(root, "/")!;
		defer free(pre);
		if (strings::hasprefix(full, pre)) {
			return strings::dup(strings::trimprefix(full, pre))!;
		};
	};
	return strings::dup(full)!;
};

// The configured theme; "auto" is Hearth in winter and the system scheme otherwise.
fn apply_theme(th: *theme::theme, want: str, dir: str) void = {
	let name = want;
	if (name == "auto") {
		name = if (mood::winter(mood::now())) "hearth" else "default";
	};
	if (!theme::select(th, name, dir)) {
		fmt::errorfln("leveret: no theme named {}, using the default", name)!;
	};
};

fn prompt_new_file(a: *app) void = {
	const d = base_dir(a);
	defer free(d);
	const r = rel_path(a.root, d);
	defer free(r);
	let init = r;
	let joined = "";
	if (len(r) > 0) {
		joined = strings::concat(r, "/")!;
		init = joined;
	};
	ui_open_prompt(&a.u, action::NEW_FILE, "New file",
		"Name or path; folders are created for you", init);
	if (len(joined) > 0) {
		free(joined);
	};
};

fn prompt_new_folder(a: *app) void = {
	const d = base_dir(a);
	defer free(d);
	const r = rel_path(a.root, d);
	defer free(r);
	let init = r;
	let joined = "";
	if (len(r) > 0) {
		joined = strings::concat(r, "/")!;
		init = joined;
	};
	ui_open_prompt(&a.u, action::NEW_FOLDER, "New folder", "Folder name", init);
	if (len(joined) > 0) {
		free(joined);
	};
};

fn prompt_rename(a: *app) void = {
	let src = a.u.sel_path;
	if (len(src) == 0) {
		src = cur(a).path;
	};
	if (len(src) == 0) {
		say(a, "Nothing to rename");
		return;
	};
	set_str(&a.target, src);
	const r = rel_path(a.root, a.target);
	defer free(r);
	ui_open_prompt(&a.u, action::RENAME, "Rename", "New name or path", r);
};

// What the replacement is going to touch, then the question.
fn replace_preview(a: *app, repl: str) void = {
	const files = project::files(a.root, 20000);
	defer project::free_list(files);
	const (hit, n) = project::matching(a.root, files, a.rfind);
	defer project::free_list(hit);
	if (n == 0) {
		say(a, "Nothing found");
		return;
	};
	free(a.rwith);
	a.rwith = strings::dup(repl)!;
	free(a.del_title);
	a.del_title = fmt::asprintf("Replace {} matches in {} files?", n, len(hit))!;
	let items: []str = [];
	append(items, strings::dup("Replace all")!)!;
	append(items, strings::dup("Cancel")!)!;
	ui_open_list(&a.u, action::REPLACE_GO, a.del_title,
		"Files are rewritten on disk; open tabs with unsaved changes are skipped", items);
	a.u.list_sel = 1;
};

// Open files with unsaved changes are left out: the editor's copy is the newer one.
fn do_replace_project(a: *app) void = {
	const files = project::files(a.root, 20000);
	defer project::free_list(files);
	const (hit, _) = project::matching(a.root, files, a.rfind);
	defer project::free_list(hit);
	let ok: []str = [];
	defer free(ok);
	let skipped = 0z;
	for (let h .. hit) {
		const full = paths::resolve(a.root, h);
		defer free(full);
		const at = find_doc(a, full);
		if (at < len(a.docs) && a.docs[at].ed.modified) {
			skipped += 1;
		} else {
			append(ok, h)!;
		};
	};
	const (n, failed) = project::replace(a.root, ok, a.rfind, a.rwith);
	for (let h .. ok) {
		const full = paths::resolve(a.root, h);
		defer free(full);
		const at = find_doc(a, full);
		if (at < len(a.docs)) {
			reload_doc(a, at);
		};
	};
	ui_refresh(&a.u);
	let msg = fmt::asprintf("Replaced {} matches", n)!;
	if (skipped > 0 || failed > 0) {
		const more = fmt::asprintf("{}; {} files skipped", msg, skipped + failed)!;
		free(msg);
		msg = more;
	};
	defer free(msg);
	say(a, msg);
	notice(a, if (failed > 0) 1u8 else 0u8, "files", "Replace in project", msg, action::NONE, false);
};

fn undo_step(a: *app, redo: bool) void = {
	roll_begin(a);
	if (redo) {
		editor::redo(ted(a));
	} else {
		editor::undo(ted(a));
	};
	roll_step(a);
};

fn prompt_delete(a: *app) void = {
	let src = a.u.sel_path;
	if (len(src) == 0) {
		src = cur(a).path;
	};
	if (len(src) == 0 || !strings::hasprefix(src, a.root) || src == a.root) {
		say(a, "Nothing to delete");
		return;
	};
	set_str(&a.target, src);
	free(a.del_title);
	a.del_title = fmt::asprintf("Delete {}?", paths::basename(src))!;
	let items: []str = [];
	append(items, strings::dup("Delete")!)!;
	append(items, strings::dup("Cancel")!)!;
	ui_open_list(&a.u, action::DELETE, a.del_title, "There is no undo: the file is removed from the disk", items);
	// the safe answer is the one under the cursor
	a.u.list_sel = 1;
};

// Removes a.target from the disk and closes the tabs that showed it. Tabs with unsaved changes
// stay: that text may be the only copy left.
fn do_delete(a: *app) void = {
	const p = strings::dup(a.target)!;
	defer free(p);
	if (!strings::hasprefix(p, a.root) || p == a.root) {
		return;
	};
	let gone: (void | fs::error) = void;
	if (os::readlink(p) is str) {
		// only the link: following it could empty a folder somewhere else
		gone = os::remove(p);
	} else {
		match (os::stat(p)) {
		case let st: fs::filestat =>
			gone = if (fs::isdir(st.mode)) os::rmdirall(p) else os::remove(p);
		case let e: fs::error =>
			gone = e;
		};
	};
	match (gone) {
	case void => void;
	case let e: fs::error =>
		say_error(a, "Could not delete", e);
		ui_refresh(&a.u);
		return;
	};
	for (let i = len(a.docs); i > 0; i -= 1) {
		const dp = a.docs[i - 1].path;
		const inside = dp == p || (strings::hasprefix(dp, p) && strings::hasprefix(strings::trimprefix(dp, p), "/"));
		if (inside && !a.docs[i - 1].ed.modified) {
			close_tab(a, i - 1);
		};
	};
	if (a.u.sel_path == p) {
		ui_select(&a.u, paths::dirname(p));
	};
	ui_refresh(&a.u);
	say(a, "Deleted");
	notice(a, 0, "files", "Deleted", paths::basename(p), action::NONE, false);
};

fn prompt_save_as(a: *app) void = {
	const r = rel_path(a.root, cur(a).path);
	defer free(r);
	ui_open_prompt(&a.u, action::SAVE_AS, "Save as", "File name or path", r);
};

fn do_save(a: *app) void = {
	const d = cur(a);
	if (d.pic != null) {
		say(a, "Pictures are view-only");
		return;
	};
	if (len(d.path) == 0) {
		prompt_save_as(a);
		return;
	};
	const now = stamp_of(d.path);
	if (d.disk.known && now.known && !same_stamp(now, d.disk) && !d.overwrite_armed) {
		d.overwrite_armed = true;
		say(a, "The file changed on disk: save again to overwrite it");
		notice(a, 1, "files", "File changed on disk", paths::basename(d.path), action::NONE, false);
		return;
	};
	match (unsavable(&d.ed)) {
	case let r: rune =>
		const m = fmt::asprintf("'{}' does not fit {}: click the encoding below to change it",
			r, charset::name(d.ed.enc))!;
		defer free(m);
		say(a, m);
		notice(a, 2, "files", "Not saved", m, action::NONE, true);
		return;
	case void => void;
	};
	if (save(&d.ed, d.path)) {
		pet::saved(&a.pet.p, sdl_get_ticks());
		d.disk = stamp_of(d.path);
		d.stale = false;
		d.overwrite_armed = false;
		ui_refresh(&a.u);
		lsp_saved(a, d);
		build_saved(a, d.path);
		git_poke(a);
		say(a, "Saved");
		notice(a, 0, "files", "Saved", paths::basename(d.path), action::NONE, false);
	} else {
		say(a, "Could not save the file");
		notice(a, 2, "files", "Could not save the file", d.path, action::NONE, true);
	};
};

// Keeps a copy of unsaved work so a crash doesn't lose it. Runs only after the typing stops.
fn backup_docs(a: *app) void = {
	for (let i = 0z; i < len(a.docs); i += 1) {
		const d = &a.docs[i];
		if (len(d.path) == 0) {
			continue;
		};
		if (huge(d)) {
			// a copy of every edit of a huge file would stall typing
			continue;
		};
		if (!d.ed.modified) {
			if (d.backed) {
				session::backup_remove(d.path);
				d.backed = false;
			};
			continue;
		};
		if (d.backed && d.backup_serial == d.ed.last.serial) {
			continue;
		};
		const data = buffer::to_bytes(&d.ed.buf);
		defer free(data);
		session::backup_write(d.path, data);
		d.backed = true;
		d.backup_serial = d.ed.last.serial;
	};
};

// After a crash the backup is newer than the file: offer its text as an unsaved edit.
fn recover_backup(a: *app, i: size) void = {
	const d = &a.docs[i];
	const st = match (os::stat(d.path)) {
	case let st: fs::filestat =>
		yield st;
	case fs::error =>
		return;
	};
	const data = match (session::backup_read(d.path, st.mtime.sec)) {
	case let b: []u8 =>
		yield b;
	case void =>
		return;
	};
	defer free(data);
	const now = buffer::to_bytes(&d.ed.buf);
	defer free(now);
	if (bytes::equal(data, now)) {
		session::backup_remove(d.path);
		return;
	};
	editor::replace_text(&d.ed, 0, d.ed.buf.length, data);
	editor::set_cursor(&d.ed, 0, false);
	say(a, "Recovered unsaved changes from the last session");
	notice(a, 1, "files", "Recovered unsaved changes", paths::basename(d.path), action::NONE, true);
};

// Re-reads document i from disk. The old text stays one undo away.
fn reload_doc(a: *app, i: size) void = {
	const d = &a.docs[i];
	if (len(d.path) == 0) {
		return;
	};
	match (d.pic) {
	case let pv: *picview =>
		// decoded again on the next frame
		pic_unload(pv);
		d.disk = stamp_of(d.path);
		return;
	case null => void;
	};
	const data = match (read_file(d.path)) {
	case let b: []u8 =>
		yield b;
	case void =>
		say(a, "Could not read the file");
		return;
	};
	defer free(data);
	const old = d.ed.cur;
	d.ed.enc = kind_for(data, d.ed.enc);
	const text = charset::decode(data, d.ed.enc);
	defer free(text);
	d.ed.crlf = editor::looks_crlf(text);
	d.ed.indent = editor::detect_indent(text);
	editor::replace_text(&d.ed, 0, d.ed.buf.length, text);
	editor::set_cursor(&d.ed, old, false);
	editor::mark_saved(&d.ed);
	d.disk = stamp_of(d.path);
	d.stale = false;
	d.overwrite_armed = false;
	const m = fmt::asprintf("Reloaded {}", paths::basename(d.path))!;
	defer free(m);
	say(a, m);
};

// Notices when the open file was changed or deleted by another program.
fn check_disk(a: *app) void = {
	const d = cur(a);
	if (len(d.path) == 0 || !d.disk.known) {
		return;
	};
	const now = stamp_of(d.path);
	if (same_stamp(now, d.disk)) {
		return;
	};
	const name = paths::basename(d.path);
	if (!now.known) {
		const m = fmt::asprintf("{} was deleted on disk", name)!;
		defer free(m);
		say(a, m);
		d.disk.known = false;
		return;
	};
	if (!d.ed.modified) {
		reload_doc(a, a.active);
	} else if (!d.stale) {
		d.stale = true;
		const m = fmt::asprintf("{} changed on disk: Ctrl+Shift+R reloads it", name)!;
		defer free(m);
		say(a, m);
	};
};

fn parent_of(full: str) str = paths::dirname(full);

// Creates the folders for file full and an empty file.
fn create_empty_file(a: *app, full: str) bool = {
	match (os::mkdirs(parent_of(full), 0o755: fs::mode)) {
	case void => void;
	case let e: fs::error =>
		say_error(a, "Could not create the folder", e);
		return false;
	};
	return write_file(full, []);
};

// ---- pick lists: theme chooser, quick open ----

fn open_theme_list(a: *app) void = {
	const dir = config::themes_dir();
	defer free(dir);
	free(a.theme_was);
	a.theme_was = strings::dup(a.th.name)!;
	ui_open_list(&a.u, action::THEME, "Theme", "", theme::names(dir));
	// start on the theme in use
	for (let i = 0z; i < len(a.u.list_hits); i += 1) {
		if (a.u.list_items[a.u.list_hits[i]] == a.th.name) {
			ui_list_move(&a.u, i: int);
			break;
		};
	};
};

fn open_quick(a: *app) void = {
	if (len(a.root) == 0) {
		say(a, "Open a folder first");
		return;
	};
	ui_open_list(&a.u, action::QUICK_OPEN, "Quick open", "", project::files(a.root, 20000));
};

// Runs the search typed in the dialog and shows the matching lines as a list.
fn run_search(a: *app, needle: str) void = {
	if (len(a.root) == 0) {
		say(a, "Open a folder first");
		return;
	};
	project::free_hits(a.found);
	const files = project::files(a.root, 20000);
	defer project::free_list(files);
	a.found = project::grep(a.root, files, needle, 500);
	if (len(a.found) == 0) {
		say(a, "Nothing found");
		return;
	};
	let items: []str = [];
	for (let i = 0z; i < len(a.found); i += 1) {
		const h = a.found[i];
		append(items, fmt::asprintf("{}:{}   {}", h.path, h.line, h.text)!)!;
	};
	// the dialog keeps its title by reference, so it has to be a literal
	ui_open_list(&a.u, action::SEARCH_HIT, "Search results", "", items);
};

// Shows the highlighted theme right away.
fn list_preview(a: *app) void = {
	if (a.u.prompt_kind != action::THEME) {
		return;
	};
	match (ui_list_current(&a.u)) {
	case let name: str =>
		const dir = config::themes_dir();
		defer free(dir);
		if (theme::select(&a.th, name, dir)) {
			invalidate_views(a);
		};
	case void => void;
	};
};

// Enter or a click on a row.
fn list_confirm(a: *app) void = {
	const kind = a.u.prompt_kind;
	const pick = match (ui_list_current(&a.u)) {
	case let p: str =>
		yield strings::dup(p)!;
	case void =>
		prompt_cancel(a);
		return;
	};
	defer free(pick);
	// found[] is in the order of the dialog's items
	const at = match (ui_list_index(&a.u)) {
	case let i: size =>
		yield i;
	case void =>
		yield 0z;
	};
	ui_close_prompt(&a.u);
	switch (kind) {
	case action::THEME =>
		free(a.theme_was);
		a.theme_was = "";
		const dir = config::themes_dir();
		defer free(dir);
		if (!theme::select(&a.th, pick, dir)) {
			say(a, "Could not load that theme");
			return;
		};
		invalidate_views(a);
		if (config::save_theme(pick)) {
			const msg = fmt::asprintf("Theme: {}", pick)!;
			defer free(msg);
			say(a, msg);
		} else {
			say(a, "Theme applied, but the config file could not be updated");
		};
	case action::TRUST =>
		build_trust_pick(a, at);
	case action::TRUST_FOLDER =>
		trust_pick(a, at);
	case action::CHARSET =>
		charset_pick(a, at);
	case action::DELETE =>
		if (at == 0) {
			do_delete(a);
		};
	case action::REPLACE_GO =>
		if (at == 0) {
			do_replace_project(a);
		};
	case action::LSP_LIST =>
		server_pick(a, at);
	case action::QUICK_OPEN =>
		const full = paths::resolve(a.root, pick);
		defer free(full);
		drop_path(a, full);
	case action::SEARCH_HIT =>
		if (at >= len(a.found)) {
			return;
		};
		const full = paths::resolve(a.root, a.found[at].path);
		defer free(full);
		const line = a.found[at].line;
		drop_path(a, full);
		editor::goto_line(&cur(a).ed, line);
	case => void;
	};
};

// Esc or a click outside: closes the dialog; a theme under preview goes back.
fn prompt_cancel(a: *app) void = {
	if (a.u.prompt_kind == action::GRAVE_NOTE) {
		a.grave.offer = false;
	};
	if (a.u.prompt_kind == action::TRUST) {
		build_trust_pick(a, 2);
		return;
	};
	if (a.u.prompt_kind == action::THEME && len(a.theme_was) > 0) {
		const dir = config::themes_dir();
		defer free(dir);
		theme::select(&a.th, a.theme_was, dir);
		invalidate_views(a);
		free(a.theme_was);
		a.theme_was = "";
	};
	ui_close_prompt(&a.u);
};

// Dialog confirmation (Enter).
fn confirm_prompt(a: *app) void = {
	if (a.u.list_on) {
		list_confirm(a);
		return;
	};
	const kind = a.u.prompt_kind;
	if (kind == action::SEARCH) {
		const needle = strings::dup(ui_prompt_str(&a.u))!;
		defer free(needle);
		ui_close_prompt(&a.u);
		if (len(needle) > 0) {
			run_search(a, needle);
		};
		return;
	};
	if (kind == action::REPLACE_PROJECT) {
		const needle = strings::dup(ui_prompt_str(&a.u))!;
		ui_close_prompt(&a.u);
		if (len(needle) == 0) {
			free(needle);
			return;
		};
		free(a.rfind);
		a.rfind = needle;
		ui_open_prompt(&a.u, action::REPLACE_WITH, "Replace with",
			"Leave it empty to delete the matches", "");
		return;
	};
	if (kind == action::REPLACE_WITH) {
		const repl = strings::dup(ui_prompt_str(&a.u))!;
		defer free(repl);
		ui_close_prompt(&a.u);
		replace_preview(a, repl);
		return;
	};
	if (kind == action::GRAVE_NOTE) {
		const reason = strings::dup(ui_prompt_str(&a.u))!;
		defer free(reason);
		ui_close_prompt(&a.u);
		grave_keep(a, reason);
		return;
	};
	// no trimming for a passphrase: spaces can be part of it
	const raw = if (kind == action::GIT_PASS)
		strings::dup(ui_prompt_str(&a.u))!
	else
		strings::dup(strings::trim(ui_prompt_str(&a.u)))!;
	defer {
		const bytes = strings::toutf8(raw);
		for (let i = 0z; i < len(bytes); i += 1) {
			bytes[i] = 0;
		};
		free(raw);
	};
	ui_close_prompt(&a.u);
	if (len(raw) == 0) {
		return;
	};
	if (kind == action::GIT_PASS) {
		if (git::set_passphrase(raw)) {
			git_commit(a);
		} else {
			say(a, "Could not prepare the passphrase helper");
		};
		return;
	};
	const full = paths::resolve(a.root, raw);
	defer free(full);
	const name = paths::basename(full);

	switch (kind) {
	case action::GOTO_LINE =>
		match (strconv::stoz(raw)) {
		case let n: size =>
			editor::goto_line(&cur(a).ed, n);
		case =>
			say(a, "Not a line number");
		};
	case action::NEW_FILE =>
		if (os::exists(full)) {
			say(a, "That file already exists");
			return;
		};
		if (!create_empty_file(a, full)) {
			return;
		};
		if (len(a.root) == 0) {
			open_project(a, parent_of(full));
		} else {
			reveal(a, parent_of(full));
			ui_refresh(&a.u);
		};
		load_document(a, full);
		const m = fmt::asprintf("Created {}", name)!;
		defer free(m);
		say(a, m);
	case action::OPEN_FILE =>
		match (os::stat(full)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode)) {
				open_project(a, full);
			} else {
				load_document(a, full);
			};
		case fs::error =>
			// No such file: open an empty one, it will reach the disk on save.
			open_doc(a, editor::new(buffer::new()), full);
			const m = fmt::asprintf("New file {} (created on save)", name)!;
			defer free(m);
			say(a, m);
		};
	case action::SAVE_AS =>
		if (os::exists(full) && full != cur(a).path) {
			say(a, "That file already exists");
			return;
		};
		match (os::mkdirs(parent_of(full), 0o755: fs::mode)) {
		case void => void;
		case let e: fs::error =>
			say_error(a, "Could not create the folder", e);
			return;
		};
		set_path(a, full);
		do_save(a);
		reveal(a, parent_of(full));
		ui_refresh(&a.u);
	case action::RENAME =>
		if (full == a.target) {
			return;
		};
		if (os::exists(full)) {
			say(a, "That name is already taken");
			return;
		};
		match (os::mkdirs(parent_of(full), 0o755: fs::mode)) {
		case void => void;
		case let e: fs::error =>
			say_error(a, "Could not create the folder", e);
			return;
		};
		match (os::rename(a.target, full)) {
		case void => void;
		case let e: fs::error =>
			say_error(a, "Could not rename", e);
			return;
		};
		retarget_paths(a, a.target, full);
		ui_select(&a.u, full);
		ui_refresh(&a.u);
		say(a, "Renamed");
	case action::NEW_FOLDER =>
		match (os::mkdirs(full, 0o755: fs::mode)) {
		case void => void;
		case let e: fs::error =>
			say_error(a, "Could not create the folder", e);
			return;
		};
		reveal(a, full);
		ui_refresh(&a.u);
		ui_select(&a.u, full);
		say(a, "Folder created");
	case action::NEW_PROJECT =>
		match (os::mkdirs(full, 0o755: fs::mode)) {
		case void => void;
		case let e: fs::error =>
			say_error(a, "Could not create the project", e);
			return;
		};
		open_project(a, full);
	case action::OPEN_PROJECT =>
		match (os::stat(full)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode)) {
				open_project(a, full);
			} else {
				say(a, "That is not a folder");
			};
		case fs::error =>
			say(a, "That folder does not exist");
		};
	case => void;
	};
};

def OPACITY_STEPS: [_]u32 = [100, 92, 80, 65, 50];

fn cycle_opacity(a: *app) void = {
	const cur = (a.th.opacity * 100.0f32 + 0.5f32): u32;
	let next = OPACITY_STEPS[0];
	for (let i = 0z; i < len(OPACITY_STEPS); i += 1) {
		if (OPACITY_STEPS[i] < cur) {
			next = OPACITY_STEPS[i];
			break;
		};
	};
	a.th.opacity = (next: f32) / 100.0f32;
	a.u.opacity_pct = next;
};

fn tree_click(a: *app) void = {
	const i = a.u.picked;
	if (i >= len(a.u.tr.entries)) {
		return;
	};
	const is_dir = a.u.tr.entries[i].is_dir;
	const p = strings::dup(a.u.tr.entries[i].path)!;
	defer free(p);
	if (is_dir) {
		tree::toggle(&a.u.tr, i);
	} else if (p != cur(a).path) {
		load_document(a, p);
	};
};

fn run_action(a: *app, act: action) void = {
	switch (act) {
	case action::SIDEBAR =>
		a.u.sb_open = !a.u.sb_open;
	case action::SB_FILES, action::SB_GIT =>
		a.u.sb_mode = if (act == action::SB_GIT) 1u8 else 0u8;
		a.u.tree_scroll = 0.0f32;
		a.u.tree_scroll_cur = 0.0f32;
	case action::GIT_PANEL =>
		// the toolbar toggle: closes the tab when it is showing, opens it otherwise
		if (a.u.sb_open && a.u.sb_mode == 1) {
			a.u.sb_open = false;
		} else {
			a.u.sb_open = true;
			a.u.sb_mode = 1u8;
			a.u.tree_scroll = 0.0f32;
			a.u.tree_scroll_cur = 0.0f32;
		};
	case action::GIT_MSG => void;
	case action::LSP_LIST =>
		open_server_list(a);
	case action::GIT_COMMIT, action::GIT_ROW, action::GIT_STAGE_ONE, action::GIT_UNSTAGE_ONE,
			action::GIT_STAGE_ALL, action::GIT_UNSTAGE_ALL =>
		git_panel_action(a, act);
	case action::NEW_FILE =>
		prompt_new_file(a);
	case action::DELETE =>
		prompt_delete(a);
	case action::REPLACE_PROJECT =>
		if (len(a.root) == 0) {
			say(a, "Open a folder first");
		} else {
			ui_open_prompt(&a.u, action::REPLACE_PROJECT, "Replace in project",
				"Text to find; case is ignored unless it has capitals", "");
		};
	case action::GOTO_LINE =>
		ui_open_prompt(&a.u, action::GOTO_LINE, "Go to line",
			"Line number", "");
	case action::OPEN_FILE =>
		ui_open_prompt(&a.u, action::OPEN_FILE, "Open file",
			"Name or path; a missing file opens empty", "");
	case action::SAVE =>
		do_save(a);
	case action::RELOAD =>
		reload_doc(a, a.active);
	case action::SAVE_AS =>
		prompt_save_as(a);
	case action::RENAME =>
		prompt_rename(a);
	case action::OPEN_PROJECT =>
		let init = "~/";
		if (len(a.root) > 0) {
			init = a.root;
		};
		ui_open_prompt(&a.u, action::OPEN_PROJECT, "Open project folder",
			"Folder path", init);
	case action::NEW_PROJECT =>
		ui_open_prompt(&a.u, action::NEW_PROJECT, "New project",
			"Path of the new folder; it will be created", "~/");
	case action::NEW_FOLDER =>
		prompt_new_folder(a);
	case action::REFRESH =>
		ui_refresh(&a.u);
		git_poke(a);
		say(a, "Tree refreshed");
	case action::UNDO =>
		undo_step(a, false);
	case action::REDO =>
		undo_step(a, true);
	case action::GRAVE_NOTE =>
		grave_ask(a);
	case action::GRAVE_ADD =>
		grave_add_selection(a);
	case action::GRAVE_OPEN, action::GRAVE_OLDER, action::GRAVE_NEWER, action::GRAVE_COPY,
			action::GRAVE_FORGET, action::GRAVE_CLOSE, action::GRAVE_BODY =>
		grave_action(a, act);
	case action::OPACITY =>
		cycle_opacity(a);
	case action::ABOUT =>
		a.u.about = true;
	case action::TRUST_FOLDER =>
		trust_ask(a);
	case action::CHARSET =>
		charset_ask(a);
	case action::ACTIVITY =>
		activity_open(a);
	case action::CLOSE_ACTIVITY =>
		a.u.activity = false;
	case action::PET =>
		pet::pat(&a.pet.p, sdl_get_ticks());
	case action::CLOSE_ABOUT =>
		a.u.about = false;
	case action::PROMPT_CANCEL =>
		prompt_cancel(a);
	case action::THEME =>
		open_theme_list(a);
	case action::QUICK_OPEN =>
		open_quick(a);
	case action::SPLIT =>
		split_toggle(a);
	case action::PREVIEW =>
		pv_toggle(a);
	case action::PREVIEW_SIDE =>
		pv_beside(a);
	case action::PREVIEW_CHIP =>
		pv_chip_pick(a, a.u.picked);
	case action::SEARCH =>
		ui_open_prompt(&a.u, action::SEARCH, "Search in project",
			"Case is ignored unless the text has capitals", "");
	case action::LIST_ROW =>
		a.u.list_sel = a.u.picked;
		list_preview(a);
		confirm_prompt(a);
	case action::TREE_ROW =>
		tree_click(a);
	case action::TAB_SELECT =>
		switch_tab(a, a.u.picked);
	case action::TAB_CLOSE =>
		close_tab(a, a.u.picked);
	case action::OPEN_RECENT =>
		open_recent(a, a.u.picked);
	case action::GIT_STAGE, action::GIT_REVERT, action::GIT_NEXT, action::GIT_PREV,
			action::GIT_CLOSE, action::GIT_STAGE_FILE, action::GIT_UNSTAGE_FILE =>
		git_action(a, act);
	case action::TERMINAL =>
		tpanel_toggle(a);
	case action::BUILD =>
		bpanel_toggle(a);
	case action::BUILD_RUN =>
		build_run(a);
	case action::NOTES_CLEAR =>
		ui_notes_clear(&a.u);
	case action::NOTE_ROW =>
		const i = a.u.picked;
		if (i < len(a.u.notes)) {
			const n = &a.u.notes[i];
			a.u.menu = action::NONE;
			if (n.go == action::NONE) {
				// nothing to open: show the whole text again
				popup_add(&a.u, n.level, n.title, n.body, action::NONE, true);
			} else {
				note_go(a, n.go);
			};
		};
	case action::CARD_OPEN =>
		const i = a.u.picked;
		if (i < len(a.u.cards)) {
			const go = a.u.cards[i].go;
			popup_close(&a.u, i);
			note_go(a, go);
		};
	case action::CARD_CLOSE =>
		popup_close(&a.u, a.u.picked);
	case action::EXTERNAL_TERMINAL =>
		external_terminal(a);
	case action::FOCUS_FIND =>
		a.u.focus_repl = false;
	case action::FOCUS_REPLACE =>
		a.u.focus_repl = true;
	case action::REPLACE_ONE =>
		replace_one(a);
	case action::REPLACE_ALL =>
		replace_all(a);
	case action::FIND_TOGGLE =>
		a.u.find_replace = !a.u.find_replace;
		if (!a.u.find_replace) {
			a.u.focus_repl = false;
		};
	case action::TAB_NEW =>
		new_tab(a);
	case action::TAB_CLOSE_ACTIVE =>
		close_tab(a, a.active);
	case action::FIND =>
		open_find(a);
	case action::FIND_NEXT =>
		find_go(a, true, false);
	case action::FIND_PREV =>
		find_go(a, false, false);
	case action::FIND_CLOSE =>
		ui_close_find(&a.u);
	case action::GRAPH, action::GRAPH_FIT, action::GRAPH_RELAYOUT, action::GRAPH_REFRESH,
		action::GRAPH_OPEN, action::GRAPH_EDIT, action::GRAPH_FOCUS,
		action::GRAPH_TESTS, action::GRAPH_KINDS, action::GRAPH_COLOR, action::GRAPH_DEPTH,
		action::GRAPH_DIR, action::GRAPH_LAYOUT =>
		graph_action(a, act);
	case => void;
	};
};

// ---- find ----

fn query_sig(q: []u8) size = {
	let sig = len(q);
	for (let i = 0z; i < len(q); i += 1) {
		sig = sig * 31 + (q[i]: size);
	};
	return sig;
};

// Recomputes "n/m" for the find bar.
fn find_update_counts(a: *app) void = {
	const q = a.u.find_text;
	a.fs_serial = cur(a).ed.last.serial;
	a.fs_cur = cur(a).ed.cur;
	a.fs_anchor = cur(a).ed.anchor;
	a.fs_sig = query_sig(q);
	a.u.find_total = 0;
	a.u.find_index = 0;
	if (len(q) == 0) {
		return;
	};
	const hay = buffer::to_bytes(&cur(a).ed.buf);
	defer free(hay);
	const nocase = search::ignore_case(q);
	const (lo, hi) = editor::selection(&cur(a).ed);
	const (total, before) = search::count(hay, q, lo, nocase);
	a.u.find_total = total;
	if (hi - lo == len(q) && search::matches_at(hay, lo, q, nocase)) {
		a.u.find_index = before + 1;
	};
};

// Selects the next (or previous) match, wrapping around the document. from_start: start at the
// beginning of the selection (while typing the query), otherwise just after (or before) it, so
// repeated Enter moves on.
fn find_go(a: *app, forward: bool, from_start: bool) void = {
	const q = a.u.find_text;
	if (len(q) == 0) {
		return;
	};
	const hay = buffer::to_bytes(&cur(a).ed.buf);
	defer free(hay);
	const nocase = search::ignore_case(q);
	const (lo, hi) = editor::selection(&cur(a).ed);
	let found: (size | void) = void;
	if (forward) {
		let from = hi;
		if (from_start) {
			from = lo;
		};
		found = search::find_next(hay, q, from, nocase);
		if (found is void) {
			found = search::find_next(hay, q, 0, nocase);
		};
	} else {
		found = search::find_prev(hay, q, lo, nocase);
		if (found is void) {
			found = search::find_prev(hay, q, len(hay) + 1, nocase);
		};
	};
	match (found) {
	case let m: size =>
		editor::set_selection(&cur(a).ed, m, m + len(q));
	case void => void;
	};
	find_update_counts(a);
};

fn in_query(a: *app) bool = !(a.u.find_replace && a.u.focus_repl);

// Replaces the selected match (if the selection is one) and moves to the next match.
fn replace_one(a: *app) void = {
	const q = a.u.find_text;
	if (len(q) == 0) {
		return;
	};
	const ed = &cur(a).ed;
	const (lo, hi) = editor::selection(ed);
	const hay = buffer::to_bytes(&ed.buf);
	defer free(hay);
	if (hi - lo == len(q) && search::matches_at(hay, lo, q, search::ignore_case(q))) {
		editor::replace_text(ed, lo, hi - lo, a.u.repl_text);
	};
	find_go(a, true, false);
};

// Replaces every match in the document as one undo step.
fn replace_all(a: *app) void = {
	const q = a.u.find_text;
	if (len(q) == 0) {
		return;
	};
	const ed = &cur(a).ed;
	const hay = buffer::to_bytes(&ed.buf);
	defer free(hay);
	const (out, n) = search::replace_all(hay, q, a.u.repl_text, search::ignore_case(q));
	defer free(out);
	if (n == 0) {
		say(a, "No matches");
		return;
	};
	const pos = ed.cur;
	editor::replace_text(ed, 0, len(hay), out);
	editor::set_cursor(ed, if (pos > len(out)) len(out) else pos, false);
	const m = fmt::asprintf("Replaced {} matches", n)!;
	defer free(m);
	say(a, m);
};

fn open_replace(a: *app) void = {
	open_find(a);
	a.u.find_replace = true;
	a.u.focus_repl = len(a.u.find_text) > 0;
};

fn open_find(a: *app) void = {
	// Selected single-line text becomes the query.
	let init: []u8 = [];
	if (editor::has_selection(&cur(a).ed)) {
		const sel = editor::selected_text(&cur(a).ed);
		let one_line = len(sel) > 0 && len(sel) <= 200;
		for (let i = 0z; i < len(sel); i += 1) {
			if (sel[i] == 10) {
				one_line = false;
			};
		};
		if (one_line) {
			append(init, sel...)!;
		};
		free(sel);
	};
	ui_open_find(&a.u, init);
	free(init);
	find_update_counts(a);
};

// ---- mouse in the text ----

fn editor_click(a: *app, x: f32, y: f32, clicks: u8) void = {
	a.last_input = sdl_get_ticks();
	greet_dismiss(&a.greet);
	a.term.focus = false;
	a.quit_armed = false;
	match (cur(a).pic) {
	case let pv: *picview =>
		pic_down(pv, x, y, clicks);
		return;
	case null => void;
	};
	if (previewing(a)) {
		pv_click(a, y, clicks);
		return;
	};
	const pos = view_hit(&a.v, &a.ecv, &cur(a).ed, x, y);
	lsp_comp_close(a);
	lsp_hover_clear(a);
	if (clicks == 1 && git_gutter_click(a, x, y)) {
		return;
	};
	git_peek_close(a);
	if (clicks == 1 && (sdl_get_mod_state() & KMOD_CTRL) != 0) {
		editor::set_cursor(&cur(a).ed, pos, false);
		lsp_definition(a, pos);
		return;
	};
	if (clicks >= 3) {
		editor::select_line(&cur(a).ed, pos);
	} else if (clicks == 2) {
		editor::select_word(&cur(a).ed, pos);
	} else {
		const extend = (sdl_get_mod_state() & KMOD_SHIFT) != 0;
		editor::set_cursor(&cur(a).ed, pos, extend);
		a.dragging_text = true;
	};
};

// Sets the mouse cursor shape (created on first use).
fn apply_cursor(a: *app, kind: u32) void = {
	if (kind == a.cursor_kind || kind >= 12) {
		return;
	};
	a.cursor_kind = kind;
	match (a.cursors[kind: size]) {
	case let c: *opaque =>
		sdl_set_cursor(c);
	case null =>
		match (sdl_create_system_cursor(kind)) {
		case let c: *opaque =>
			a.cursors[kind: size] = c;
			sdl_set_cursor(c);
		case null => void;
		};
	};
};

// Keys while the input dialog is open.
fn prompt_key(a: *app, k: key_event) void = {
	const ctrl = (k.mods & KMOD_CTRL) != 0;
	if (k.key == SDLK_ESCAPE) {
		prompt_cancel(a);
	} else if (k.key == SDLK_RETURN) {
		confirm_prompt(a);
	} else if (a.u.list_on && (k.key == SDLK_UP || k.key == SDLK_DOWN
			|| k.key == SDLK_PAGEUP || k.key == SDLK_PAGEDOWN)) {
		const step = if (k.key == SDLK_UP) -1 else if (k.key == SDLK_DOWN) 1
			else if (k.key == SDLK_PAGEUP) -(LIST_ROWS: int) else (LIST_ROWS: int);
		ui_list_move(&a.u, step);
		list_preview(a);
	} else if (k.key == SDLK_BACKSPACE) {
		ui_prompt_backspace(&a.u);
		list_preview(a);
	} else if (ctrl && is_letter(k.key, SDLK_V)) {
		match (sdl_get_clipboard_text()) {
		case let p: *[*]u8 =>
			let n = 0z;
			for (p[n] != 0) {
				n += 1;
			};
			ui_prompt_insert(&a.u, p[0..n]);
			list_preview(a);
			sdl_free(p: *opaque);
		case null => void;
		};
	};
};

// ---- language-aware editing commands ----

fn do_comment(a: *app) void = {
	const (open, close) = syntax::comment_markers(tlang(a));
	if (!editor::toggle_comment(ted(a), open, close)) {
		say(a, "This language has no comment syntax");
	};
};

// The file's own style wins over the language default.
fn indent_unit(a: *app) str = {
	const found = ted(a).indent;
	if (len(found) > 0) {
		return found;
	};
	if (len(a.cfg_indent) > 0) {
		return a.cfg_indent;
	};
	return syntax::indent_unit(tlang(a));
};

// Tab indents a multi-line selection and inserts one unit otherwise; Shift+Tab removes one unit.
fn do_tab(a: *app, shift: bool) void = {
	const ed = ted(a);
	const unit = indent_unit(a);
	if (shift) {
		editor::dedent_lines(ed, unit);
		return;
	};
	const (lo, hi) = editor::selection(ed);
	if (buffer::line_of(&ed.buf, lo) != buffer::line_of(&ed.buf, hi)) {
		editor::indent_lines(ed, unit);
	} else {
		editor::insert_text(ed, strings::toutf8(unit));
	};
};

fn do_newline(a: *app) void = {
	editor::newline_indent(ted(a), indent_unit(a), syntax::colon_opens_block(tlang(a)));
};

fn type_text(a: *app, text: []u8) void = {
	editor::type_char(ted(a), text, indent_unit(a), syntax::quotes(tlang(a)));
};

fn handle_key(a: *app, k: key_event, page: size) void = {
	a.last_input = sdl_get_ticks();
	lsp_hover_clear(a);
	greet_dismiss(&a.greet);
	if ((k.mods & KMOD_CTRL) != 0 && k.key == SDLK_GRAVE) {
		tpanel_toggle(a);
		return;
	};
	if (a.term.open && a.term.focus && tpanel_key(a, k)) {
		return;
	};
	a.quit_armed = false;
	if (a.u.about || a.u.activity) {
		a.u.about = false;
		a.u.activity = false;
		return;
	};
	if (a.u.prompt) {
		prompt_key(a, k);
		return;
	};
	if (a.u.cmsg_focus && git_msg_key(a, k)) {
		return;
	};
	if (a.u.find) {
		const fctrl = (k.mods & KMOD_CTRL) != 0;
		const fshift = (k.mods & KMOD_SHIFT) != 0;
		if (k.key == SDLK_ESCAPE) {
			ui_close_find(&a.u);
			return;
		} else if (fctrl && k.key == SDLK_RETURN && a.u.find_replace) {
			replace_all(a);
			return;
		} else if (k.key == SDLK_RETURN && !in_query(a)) {
			replace_one(a);
			return;
		} else if (k.key == SDLK_RETURN || k.key == SDLK_F3) {
			find_go(a, !fshift, false);
			return;
		} else if (k.key == SDLK_BACKSPACE) {
			ui_find_backspace(&a.u);
			if (in_query(a)) {
				find_go(a, true, true);
			};
			return;
		} else if (k.key == SDLK_TAB && a.u.find_replace) {
			a.u.focus_repl = !a.u.focus_repl;
			return;
		} else if (fctrl && is_letter(k.key, SDLK_H)) {
			open_replace(a);
			return;
		} else if (!fctrl && (k.key == SDLK_DELETE || k.key == SDLK_TAB)) {
			return;
		} else if (fctrl && is_letter(k.key, SDLK_V)) {
			match (sdl_get_clipboard_text()) {
			case let p: *[*]u8 =>
				let n = 0z;
				for (p[n] != 0) {
					n += 1;
				};
				ui_find_insert(&a.u, p[0..n]);
				sdl_free(p: *opaque);
				if (in_query(a)) {
					find_go(a, true, true);
				};
			case null => void;
			};
			return;
		};
	};
	if (k.key == SDLK_ESCAPE && a.u.menu != action::NONE) {
		a.u.menu = action::NONE;
		return;
	};
	if (k.key == SDLK_ESCAPE && a.grave.open) {
		a.grave.open = false;
		return;
	};
	const ctrl = (k.mods & KMOD_CTRL) != 0;
	const shift = (k.mods & KMOD_SHIFT) != 0;
	if (ctrl && shift && is_letter(k.key, SDLK_V)) {
		pv_toggle(a);
		return;
	};
	if (previewing(a)) {
		if (pv_key(a, k)) {
			return;
		};
		// the text is hidden: nothing may edit it
		const edits = ctrl && (is_letter(k.key, SDLK_Z) || is_letter(k.key, SDLK_Y)
			|| (!shift && (is_letter(k.key, SDLK_X) || is_letter(k.key, SDLK_V) || is_letter(k.key, SDLK_D)
				|| is_letter(k.key, SDLK_H) || is_letter(k.key, SDLK_A) || is_letter(k.key, SDLK_G)
				|| is_letter(k.key, SDLK_F)))
			|| k.key == SDLK_SLASH || k.key == SDLK_SPACE || k.key == SDLK_RETURN
			|| k.key == SDLK_BACKSPACE || k.key == SDLK_DELETE);
		if (edits || (!ctrl && k.key != SDLK_F1 && k.key != SDLK_F2 && k.key != SDLK_F6)) {
			return;
		};
	};
	if (!a.gv.active) {
		if (git_key(a, k)) {
			return;
		};
		if (lsp_key(a, k)) {
			return;
		};
		if (ctrl && k.key == SDLK_SPACE) {
			lsp_complete(a);
			return;
		};
		if (k.key == SDLK_F12) {
			lsp_definition(a, cur(a).ed.cur);
			return;
		};
	};
	if (ctrl && shift && is_letter(k.key, SDLK_G)) {
		graph_toggle(a);
		return;
	};
	if (a.gv.active) {
		if (graph_key(a, k)) {
			return;
		};
		if (!a.gv.editing) {
			// Without an open node there is nothing to type into: only global shortcuts remain.
			const edits = ctrl && (is_letter(k.key, SDLK_Z) || is_letter(k.key, SDLK_Y) || is_letter(k.key, SDLK_X)
				|| is_letter(k.key, SDLK_V) || is_letter(k.key, SDLK_D) || is_letter(k.key, SDLK_H)
				|| is_letter(k.key, SDLK_A) || is_letter(k.key, SDLK_G) || is_letter(k.key, SDLK_F)
				|| k.key == SDLK_SLASH);
			if (edits || (!ctrl && k.key != SDLK_F1 && k.key != SDLK_F2)) {
				return;
			};
		};
	};
	if (cur(a).pic != null && !a.gv.active) {
		if (pic_key(a, cur(a).pic as *picview, k)) {
			return;
		};
		// no text here: only shortcuts that do not edit remain
		const edits = ctrl && (is_letter(k.key, SDLK_Z) || is_letter(k.key, SDLK_Y) || is_letter(k.key, SDLK_X)
			|| is_letter(k.key, SDLK_V) || is_letter(k.key, SDLK_D) || is_letter(k.key, SDLK_H)
			|| is_letter(k.key, SDLK_A) || is_letter(k.key, SDLK_G) || is_letter(k.key, SDLK_F)
			|| k.key == SDLK_SLASH);
		if (edits || (!ctrl && k.key != SDLK_F1 && k.key != SDLK_F2)) {
			return;
		};
	};
	if (k.key == SDLK_F1) {
		a.u.about = true;
	} else if (k.key == SDLK_F2) {
		prompt_rename(a);
	} else if (ctrl && shift && is_letter(k.key, SDLK_R)) {
		reload_doc(a, a.active);
	} else if (ctrl && is_letter(k.key, SDLK_S)) {
		if (shift) {
			prompt_save_as(a);
		} else {
			do_save(a);
		};
	} else if (ctrl && is_letter(k.key, SDLK_N)) {
		prompt_new_file(a);
	} else if (ctrl && is_letter(k.key, SDLK_O)) {
		if (shift) {
			run_action(a, action::OPEN_PROJECT);
		} else {
			run_action(a, action::OPEN_FILE);
		};
	} else if (ctrl && (k.key == SDLK_EQUALS || k.key == SDLK_PLUS || k.key == SDLK_KP_PLUS)) {
		zoom_by(a, ZOOM_STEP);
	} else if (ctrl && (k.key == SDLK_MINUS || k.key == SDLK_KP_MINUS)) {
		zoom_by(a, -ZOOM_STEP);
	} else if (ctrl && (k.key == SDLK_0 || k.key == SDLK_KP_0)) {
		zoom_to(a, font_pt);
	} else if (ctrl && shift && is_letter(k.key, SDLK_H)) {
		run_action(a, action::REPLACE_PROJECT);
	} else if (ctrl && is_letter(k.key, SDLK_H)) {
		open_replace(a);
	} else if (ctrl && k.key == SDLK_SLASH) {
		do_comment(a);
	} else if (ctrl && is_letter(k.key, SDLK_D)) {
		editor::duplicate(ted(a));
	} else if (ctrl && is_letter(k.key, SDLK_G)) {
		run_action(a, action::GOTO_LINE);
	} else if (ctrl && shift && is_letter(k.key, SDLK_F)) {
		run_action(a, action::SEARCH);
	} else if (ctrl && k.key == SDLK_BACKSLASH) {
		split_toggle(a);
	} else if (k.key == SDLK_F6 && split_live(a)) {
		swap_panes(a);
	} else if (ctrl && is_letter(k.key, SDLK_P)) {
		run_action(a, action::QUICK_OPEN);
	} else if ((k.mods & KMOD_ALT) != 0 && is_letter(k.key, SDLK_Z)) {
		say(a, if (view_wrap_toggle(&a.v)) "Wrap on" else "Wrap off");
	} else if ((k.mods & KMOD_ALT) != 0 && (k.key == SDLK_UP || k.key == SDLK_DOWN)) {
		editor::move_lines(ted(a), k.key == SDLK_UP);
	} else if (!ctrl && k.key == SDLK_TAB) {
		do_tab(a, shift);
	} else if (!ctrl && k.key == SDLK_RETURN) {
		do_newline(a);
	} else if (!ctrl && k.key == SDLK_BACKSPACE) {
		editor::backspace_smart(ted(a));
	} else if (ctrl && is_letter(k.key, SDLK_T)) {
		new_tab(a);
	} else if (ctrl && is_letter(k.key, SDLK_W)) {
		close_tab(a, a.active);
	} else if (ctrl && k.key == SDLK_TAB) {
		next_tab(a, shift);
	} else if (ctrl && is_letter(k.key, SDLK_F)) {
		open_find(a);
	} else if (k.key == SDLK_F3) {
		run_action(a, action::FIND_NEXT);
	} else if (ctrl && shift && is_letter(k.key, SDLK_B)) {
		build_run(a);
	} else if (k.key == SDLK_F8) {
		build_next(a, shift);
	} else if (ctrl && is_letter(k.key, SDLK_B)) {
		a.u.sb_open = !a.u.sb_open;
	} else if (ctrl && is_letter(k.key, SDLK_A)) {
		editor::select_all(ted(a));
	} else if (ctrl && is_letter(k.key, SDLK_C)) {
		copy_selection(ted(a));
	} else if (ctrl && is_letter(k.key, SDLK_X)) {
		copy_selection(ted(a));
		editor::delete_selection(ted(a));
	} else if (ctrl && is_letter(k.key, SDLK_V)) {
		paste(ted(a));
	} else if (ctrl && is_letter(k.key, SDLK_Z)) {
		undo_step(a, shift);
	} else if (ctrl && is_letter(k.key, SDLK_Y)) {
		undo_step(a, true);
	} else if (!ctrl && (k.key == SDLK_UP || k.key == SDLK_DOWN)
			&& view_move_rows(&a.v, &a.ecv, ted(a), if (k.key == SDLK_UP) -1 else 1, shift)) {
		void;
	} else {
		apply_key(ted(a), k.key, shift, page);
	};
};

// Column number (in characters, from 1) for the status bar.
fn column_of(ed: *editor::editor) size = {
	const b = &ed.buf;
	const ls = buffer::line_start(b, buffer::line_of(b, ed.cur));
	let col = 1z;
	for (let i = ls; i < ed.cur; i += 1) {
		if ((buffer::byte_at(b, i) & 0xC0) != 0x80) {
			col += 1;
		};
	};
	return col;
};

export fn main() void = {
	// leveret [file or folder] - the font is found automatically (LEVERET_FONT or typical paths).
	// The old form leveret font.ttf [file] also works.
	let cfg = config::load();
	defer config::finish(&cfg);
	for (let i = 0z; i < len(cfg.problems); i += 1) {
		fmt::errorln(cfg.problems[i])!;
	};
	if (cfg.font_size > 0.0f32) {
		font_pt = cfg.font_size;
	};
	if (cfg.tab_width > 0) {
		tab_width = cfg.tab_width;
	};
	let arg = "";
	let fontpath = "";
	let have_font = false;
	fallback_first = cfg.fallback_font;
	match (find_font(cfg.font)) {
	case let f: str =>
		fontpath = f;
		have_font = true;
	case void => void;
	};
	for (let i = 1z; i < len(os::args); i += 1) {
		if (strings::hassuffix(os::args[i], ".ttf")) {
			fontpath = os::args[i];
			have_font = true;
		} else {
			arg = os::args[i];
		};
	};
	if (!have_font) {
		fmt::fatal("no monospace font found: set LEVERET_FONT=/path/to/font.ttf");
	};

	// What to open: a file, a project folder or nothing.
	let start_path = "";
	let start_root = "";
	if (len(arg) > 0) {
		const full = paths::resolve("", arg);
		let is_dir = false;
		match (os::stat(full)) {
		case let st: fs::filestat =>
			is_dir = fs::isdir(st.mode);
		case fs::error => void;
		};
		if (is_dir) {
			start_root = full;
		} else {
			start_path = full;
			start_root = strings::dup(paths::dirname(full))!;
		};
	};

	let ed = match (open_editor(start_path)) {
	case let e: editor::editor =>
		yield e;
	case void =>
		return; // reason already printed
	};

	let th = theme::new();
	defer theme::finish(&th);
	if (cfg.opacity >= 0 && os::getenv("LEVERET_OPACITY") is void) {
		th.opacity = (cfg.opacity: f32) / 100.0f32;
	};
	const themes = config::themes_dir();
	defer free(themes);
	apply_theme(&th, cfg.theme, themes);
	theme::poll(&th);

	const hint_k = cstr("SDL_APP_ID");
	defer free(hint_k);
	const hint_v = cstr("leveret");
	defer free(hint_v);
	sdl_set_hint(&hint_k[0]: *const c::char, &hint_v[0]: *const c::char);

	if (!sdl_init(SDL_INIT_VIDEO) || !ttf_init()) {
		fmt::fatal("could not start SDL or SDL_ttf");
	};
	defer sdl_quit();
	defer ttf_quit();

	const title = cstr("Leveret");
	defer free(title);
	const flags = SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY | SDL_WINDOW_TRANSPARENT;
	const win = match (sdl_create_window(&title[0]: *const c::char, 1200, 760, flags)) {
	case let w: *opaque =>
		yield w;
	case null =>
		fmt::fatal("could not create the window");
	};
	const ren = match (sdl_create_renderer(win, null)) {
	case let r: *opaque =>
		yield r;
	case null =>
		fmt::fatal("could not create the renderer");
	};
	sdl_set_render_vsync(ren, 1);
	sdl_set_render_draw_blend_mode(ren, SDL_BLENDMODE_BLEND);
	sdl_start_text_input(win);
	apply_icon(win);

	let scale = sdl_get_window_display_scale(win);
	if (scale < 0.5f32) {
		scale = 1.0f32;
	};
	const efont = match (open_font(fontpath, font_pt * scale)) {
	case let f: *opaque =>
		yield f;
	case null =>
		fmt::fatal("could not open the font");
	};
	const font = match (open_font(fontpath, font_pt * scale)) {
	case let f: *opaque =>
		yield f;
	case null =>
		fmt::fatal("could not open the font");
	};

	const gfont = match (open_font(fontpath, GRAPH_PT * scale)) {
	case let f: *opaque =>
		yield f;
	case null =>
		fmt::fatal("could not open the font");
	};

	const page0 = canvas {
		ren = ren, font = font, ox = 0.0, oy = 0.0, w = 0.0, h = 0.0, lh = 1.0, scale = 1.0,
	};
	let a = app {
		pet = petui_new(cfg.pet),
		tr = trustui_new(),
		act = activityui { ... },
		docs = [],
		active = 0,
		close_armed = 1,
		root = "",
		target = "",
		del_title = "",
		grave = grave_new(),
		pv = [pv_new(), pv_new()],
		pvf = pvfonts { faces = [null...], pt = 0.0 },
		rfind = "",
		rwith = "",
		th = th,
		theme_was = "",
		found = [],
		v = view_new(),
		u = ui_new(),
		win = win,
		ren = ren,
		font = font,
		efont = efont,
		ed_pt = font_pt,
		cfg_indent = cfg.indent,
		recent = session::recent_load(),
		term = tpanel_new(),
		bp = bpanel_new(),
		feed = feed_idle(),
		feed_url = "",
		trusted = session::trusted(),
		feed_next = 0,
		l = lsp_new(),
		g = git_new(),
		term_area_h = 1.0,
		term_area_bottom = 0.0,
		greet = greet { font = null, glyphs = [], title_w = 0.0, title_h = 0.0, subtitle = "", scene = mood::scene::MOTES, winter = false, born = 0, gone_at = 0, sticky = false },
		fontpath = fontpath,
		upath = fontpath,
		retro_fonts = false,
		scale = scale,
		running = true,
		quit_armed = false,
		last_input = sdl_get_ticks(),
		ecv = page0,
		earea = page0,
		split = false,
		split_at = 0.5,
		split_drag = false,
		v2 = view_new(),
		other = 0,
		right = false,
		dragging_text = false,
		cursors = [null...],
		cursor_kind = 0,
		fs_serial = 0,
		fs_cur = 0,
		fs_anchor = 0,
		fs_sig = 0,
		gv = gview_new(gfont, scale),
	};
	lsp_configure(&a.l, &cfg);
	bpanel_configure(&a.bp, &cfg);
	feed_start(&a, &cfg);
	git_configure(&a, cfg.git, cfg.git_blame);
	a.v.bars = true;
	a.v2.bars = true;
	a.v.map_on = cfg.minimap;
	a.v2.map_on = cfg.minimap;
	a.v.wrap_cfg = cfg.wrap;
	a.v2.wrap_cfg = cfg.wrap;
	append(a.docs, new_doc(ed, ""))!;
	a.close_armed = len(a.docs);
	view_set_mascot(&a.v, load_mascot(ren));
	a.u.icons = load_icons(ren);
	a.u.opacity_pct = (a.th.opacity * 100.0f32 + 0.5f32): u32;
	if (len(start_path) > 0) {
		set_path(&a, start_path);
		note_recent(&a, start_path);
		recover_backup(&a, 0);
		free(start_path);
		ui_select(&a.u, cur(&a).path);
	};
	if (len(start_root) > 0) {
		set_str(&a.root, start_root);
		if (len(arg) > 0 && len(a.docs[0].path) == 0) {
			note_recent(&a, start_root);
		};
		free(start_root);
		ui_set_project(&a.u, a.root);
	};
	if (len(arg) == 0 && cfg.restore_session) {
		restore_session(&a);
	};
	news_check(&a);
	{
		const empty = len(a.docs) == 1 && len(a.docs[0].path) == 0 && a.docs[0].ed.buf.length == 0;
		const name = mood::user_name();
		defer free(name);
		const gfont = match (find_asset("greeting.ttf")) {
		case let p: str =>
			yield p;
		case void =>
			yield strings::dup(a.fontpath)!;
		};
		defer free(gfont);
		a.greet = greet_new(ren, gfont, 54.0f32 * a.scale, mood::now(), name, empty);
	};

	let q = queue { raw = [0...] };
	let last_theme = sdl_get_ticks();
	let last_ns = sdl_get_ticks_ns();
	let shown_modified = cur(&a).ed.modified;
	let shown_warn = false;
	let shown_path = strings::dup(cur(&a).path)!;
	let p = pace { animating = true, wake_ms = 0 };
	let ui_busy = true;
	set_title(win, cur(&a).path, cur(&a).ed.modified, false);

	for (a.running) {
		// While something is moving, do not sleep (vsync sets the pace); otherwise wait for
		// an event or for the moment the cursor should blink.
		let timeout: i32 = 0;
		if (!p.animating && !ui_busy) {
			timeout = p.wake_ms: i32;
			// 0 is "until input", not "do not wait"
			if (timeout == 0 || timeout > 250) {
				timeout = 250; // to check the theme once a second
			};
			if (a.u.prompt && timeout > 33) {
				timeout = 33; // cursor blink in the dialog
			};
		};

		let cw = 0;
		let ch = 0;
		sdl_get_current_render_output_size(ren, &cw, &ch);
		let ww = 0;
		let wh = 0;
		sdl_get_window_size(win, &ww, &wh);
		let ratio = 1.0f32;
		if (ww > 0) {
			ratio = (cw: f32) / (ww: f32);
		};
		const lh = ttf_get_font_line_skip(a.efont): f32;
		const page_cv = canvas {
			ren = ren, font = a.efont, ox = 0.0, oy = 0.0,
			w = (cw: f32) - a.u.sb_cur, h = (ch: f32) - (TOOLBAR_H + STATUS_H) * a.scale,
			lh = lh, scale = a.scale,
		};
		const page = visible_rows(&page_cv, MARGIN_Y);

		let ev = wait_event(&q, timeout);
		for (true) {
			match (ev) {
			case let s: signal =>
				if (s == signal::NONE) {
					break;
				};
				if (s == signal::QUIT) {
					edit_close(&a, true);
					if (any_modified(&a) && !a.quit_armed) {
						// The first close with unsaved changes only warns.
						a.quit_armed = true;
					} else {
						a.running = false;
					};
				};
			case let w: wheel_event =>
				lsp_hover_clear(&a);
				if (in_panel(&a.term, a.u.mx, a.u.my)) {
					tpanel_wheel(&a.term, w.dy);
				} else if (in_bpanel(&a.bp, a.u.mx, a.u.my)) {
					bpanel_wheel(&a.bp, w.dy);
				} else if (a.gv.active && a.u.mx > a.u.sb_cur && !ui_modal(&a.u)) {
					graph_wheel(&a, w.dy, (sdl_get_mod_state() & KMOD_CTRL) != 0);
				} else if (cur(&a).pic != null && a.u.mx > a.u.sb_cur && !ui_modal(&a.u)) {
					pic_wheel(&a, cur(&a).pic as *picview, w.dy);
				} else if ((sdl_get_mod_state() & KMOD_CTRL) != 0 && a.u.mx > a.u.sb_cur) {
					if (w.dy > 0.0f32) {
						zoom_by(&a, ZOOM_STEP);
					} else if (w.dy < 0.0f32) {
						zoom_by(&a, -ZOOM_STEP);
					};
				} else if (!grave_wheel(&a, w.dy) && !ui_wheel(&a.u, w.dy, lh) && !pv_wheel(&a, a.u.mx, w.dy)) {
					if (in_other_pane(&a, a.u.mx)) {
						view_wheel(&a.v2, w.dx, w.dy, lh);
					} else {
						view_wheel(&a.v, w.dx, w.dy, lh);
					};
				};
			case let m: mouse_event =>
				const mxp = m.x * ratio;
				const myp = m.y * ratio;
				if (m.kind == 0) {
					ui_mouse_move(&a.u, mxp, myp, a.scale, cw: f32);
					if (!a.gv.active && !ui_modal(&a.u) && !a.dragging_text && mxp > a.u.sb_cur
							&& !in_panel(&a.term, mxp, myp) && !in_bpanel(&a.bp, mxp, myp) && a.u.menu == action::NONE
							&& !(pv_at(&a, mxp) is size)) {
						lsp_hover_move(&a, mxp, myp);
					} else {
						lsp_hover_clear(&a);
					};
					bpanel_move(&a, mxp, myp);
					if (a.split_drag) {
						split_move(&a, mxp);
						a.last_input = sdl_get_ticks();
					};
					if (a.term.selecting || a.term.resizing) {
						tpanel_move(&a, mxp, myp, a.term_area_h, a.term_area_bottom);
					};
					if (a.gv.drag != drag_kind::NONE) {
						graph_move(&a, mxp, myp);
					};
					match (cur(&a).pic) {
					case let pv: *picview =>
						pic_move(pv, mxp, myp);
					case null => void;
					};
					a.v.hot = if (a.gv.active || ui_modal(&a.u) || in_other_pane(&a, mxp)) 0u8
						else bars_hit(&a.v, &a.ecv, mxp, myp);
					if (a.v.drag != 0) {
						bars_move(&a.v, &a.ecv, &cur(&a).ed, myp);
						a.last_input = sdl_get_ticks();
					};
					if (a.dragging_text) {
						const pos = view_hit(&a.v, &a.ecv, &cur(&a).ed, mxp, myp);
						editor::set_cursor(&cur(&a).ed, pos, true);
						a.last_input = sdl_get_ticks();
					};
				} else if (m.kind == 1 && m.button == 1 && (tpanel_down(&a, mxp, myp) || bpanel_down(&a, mxp, myp))) {
					a.last_input = sdl_get_ticks();
				} else if (m.kind == 1 && m.button == 3 && !ui_modal(&a.u) && ui_context(&a.u, mxp, myp)) {
					a.last_input = sdl_get_ticks();
				} else if (m.kind == 1 && m.button != 1 && a.gv.active && !ui_modal(&a.u) && in_area(&a.gv, mxp, myp)) {
					graph_down(&a, mxp, myp, m.clicks, m.button);
				} else if (m.kind == 1 && m.button == 1) {
					const act = ui_mouse_down(&a.u, mxp, myp);
					a.u.cmsg_focus = act == action::GIT_MSG;
					if (act == action::EDITOR) {
						if (a.gv.active) {
							graph_down(&a, mxp, myp, m.clicks, 1);
						} else if (over_divider(&a, mxp, myp)) {
							// a double click puts it back in the middle
							if (m.clicks >= 2) {
								a.split_at = 0.5;
							} else {
								a.split_drag = true;
							};
						} else {
							if (in_other_pane(&a, mxp)) {
								swap_panes(&a);
								editor_click(&a, mxp, myp, m.clicks);
							} else if (cur(&a).pic != null || previewing(&a) || !bars_down(&a.v, &a.ecv, &cur(&a).ed, mxp, myp)) {
								editor_click(&a, mxp, myp, m.clicks);
							};
						};
					} else {
						run_action(&a, act);
					};
				} else if (m.kind == 2) {
					tpanel_up(&a.term);
					a.bp.resizing = false;
					ui_mouse_up(&a.u);
					a.dragging_text = false;
					a.split_drag = false;
					a.v.drag = 0;
					match (cur(&a).pic) {
					case let pv: *picview =>
						pv.drag = false;
					case null => void;
					};
					graph_up(&a);
				};
			case let t: text_event =>
				a.last_input = sdl_get_ticks();
				greet_dismiss(&a.greet);
				a.quit_armed = false;
				if (a.u.prompt) {
					ui_prompt_insert(&a.u, t.text);
					list_preview(&a);
				} else if (a.u.cmsg_focus) {
					ui_cmsg_insert(&a.u, t.text);
				} else if (a.u.find) {
					ui_find_insert(&a.u, t.text);
					if (in_query(&a)) {
						find_go(&a, true, true);
					};
				} else if (a.term.open && a.term.focus) {
					tpanel_text(&a.term, t.text);
				} else if ((cur(&a).pic != null || previewing(&a)) && !a.gv.active) {
					// nothing to type into on a picture or a preview
					void;
				} else if (!a.u.about && !a.u.activity && (!a.gv.active || a.gv.editing)) {
					lsp_hover_clear(&a);
					type_text(&a, t.text);
					if (!a.gv.active && len(t.text) == 1 && !a.l.comp_open) {
						const ed = &cur(&a).ed;
						const dot = t.text[0] == '.';
						const path = t.text[0] == ':' && ed.cur >= 2
							&& buffer::byte_at(&ed.buf, ed.cur - 2) == ':';
						if (dot || path) {
							lsp_complete(&a);
						};
					};
				};
			case let d: drop_event =>
				defer free(d.path);
				drop_path(&a, d.path);
			case let k: key_event =>
				handle_key(&a, k, page);
			};
			ev = poll_event(&q);
		};

		// Caelestia theme and window scale: checked once a second.
		const now = sdl_get_ticks();
		if (now - last_theme >= 1000) {
			last_theme = now;
			if (!a.gv.active) {
				check_disk(&a);
			};
			if (sdl_get_ticks() - a.last_input >= 2000) {
				backup_docs(&a);
			};
			if (theme::poll(&a.th)) {
				invalidate_views(&a);
			};
			const ns = sdl_get_window_display_scale(win);
			if (ns >= 0.5f32 && ns != a.scale) {
				match (open_font(a.upath, font_pt * ns)) {
				case let nf: *opaque =>
					close_font(a.font);
					a.font = nf;
					match (open_font(a.fontpath, a.ed_pt * ns)) {
					case let ef: *opaque =>
						close_font(a.efont);
						a.efont = ef;
					case null => void;
					};
					match (open_font(a.fontpath, GRAPH_PT * ns)) {
					case let gf: *opaque =>
						close_font(a.gv.gfont);
						a.gv.gfont = gf;
						a.gv.g_lh = ttf_get_font_line_skip(gf): f32;
						a.gv.scale = ns;
						view_invalidate(&a.gv.pv);
						view_invalidate(&a.gv.edv);
						atlas_drop(&a.gv);
						if (a.gv.built) {
							gview_resize(&a.gv);
						};
					case null => void;
					};
					a.scale = ns;
					invalidate_views(&a);
					ui_flush(&a.u);
				case null => void;
				};
			};
		};

		if (cur(&a).ed.modified != shown_modified || a.quit_armed != shown_warn || cur(&a).path != shown_path) {
			shown_modified = cur(&a).ed.modified;
			shown_warn = a.quit_armed;
			free(shown_path);
			shown_path = strings::dup(cur(&a).path)!;
			set_title(win, cur(&a).path, cur(&a).ed.modified, a.quit_armed);
		};

		// Data for the status bar.
		a.u.file_path = cur(&a).path;
		a.u.lang_name = if (cur(&a).pic != null) "Image" else syntax::name(a.v.lang);
		a.u.modified = cur(&a).ed.modified;
		a.u.enc = cur(&a).ed.enc;
		a.u.crlf = cur(&a).ed.crlf;
		delete(a.u.tab_paths[..]);
		delete(a.u.tab_mod[..]);
		for (let i = 0z; i < len(a.docs); i += 1) {
			append(a.u.tab_paths, a.docs[i].path)!;
			append(a.u.tab_mod, a.docs[i].ed.modified)!;
		};
		a.u.recent = a.recent;
		a.u.term_on = a.term.open;
		a.u.build_on = a.bp.open;
		a.u.tab_active = a.active;
		a.u.line = buffer::line_of(&cur(&a).ed.buf, cur(&a).ed.cur) + 1;
		a.u.col = column_of(&cur(&a).ed);
		pet_watch(&a);
		const lsp_wait = lsp_tick(&a) || build_tick(&a) || feed_tick(&a);
		const git_wait = git_tick(&a);
		const index_wake = index_tick(&a);
		const verify_wake = verify_tick(&a);

		sdl_get_current_render_output_size(ren, &cw, &ch);
		const now_ns = sdl_get_ticks_ns();
		let dt = ((now_ns - last_ns): f32) / 1000000000.0f32;
		last_ns = now_ns;
		if (dt > 0.05f32) {
			dt = 0.05f32;
		};
		if (dt < 0.001f32) {
			dt = 0.001f32;
		};
		a.u.retro = a.th.retro;
		if (a.th.retro != a.retro_fonts) {
			set_ui_font(&a, a.th.retro);
		};

		const lay = ui_layout(&a.u, cw: f32, ch: f32, a.scale, dt);
		const full = canvas {
			ren = ren, font = a.font, ox = 0.0, oy = 0.0,
			w = cw: f32, h = ch: f32,
			lh = ttf_get_font_line_skip(a.font): f32, scale = a.scale,
		};
		const term_h = tpanel_height(&a.term, lay.h, dt);
		const bp_h = bpanel_height(&a.bp, lay.h, dt);
		a.term_area_h = lay.h;
		a.term_area_bottom = lay.y + lay.h;
		let ecv = full;
		ecv.font = a.efont;
		ecv.lh = ttf_get_font_line_skip(a.efont): f32;
		ecv.ox = lay.x;
		ecv.oy = lay.y;
		ecv.w = lay.w;
		ecv.h = lay.h - term_h - bp_h;

		// Background. The window buffer is premultiplied, so the color is multiplied by alpha by hand.
		const a8 = (a.th.opacity * 255.0f32): u8;
		sdl_set_render_draw_color(
			ren,
			premul(a.th.bg.r, a8),
			premul(a.th.bg.g, a8),
			premul(a.th.bg.b, a8),
			a8,
		);
		sdl_render_clear(ren);

		const idle = sdl_get_ticks() - a.last_input;
		a.earea = ecv;
		a.ecv = if (split_live(&a)) pane_canvas(&a, a.right) else ecv;
		if (a.u.find) {
			if (a.fs_serial != cur(&a).ed.last.serial || a.fs_cur != cur(&a).ed.cur || a.fs_anchor != cur(&a).ed.anchor || a.fs_sig != query_sig(a.u.find_text)) {
				find_update_counts(&a);
			};
			view_set_find(&a.v, a.u.find_text);
		} else {
			const none: []u8 = [];
			view_set_find(&a.v, none);
		};
		if (a.gv.active) {
			p = graph_frame(&a, &full, lay, &a.th, now_ns, idle, dt);
		} else if (cur(&a).pic != null) {
			pic_draw(&a, cur(&a).pic as *picview);
			p = pace { animating = false, wake_ms = 0 };
		} else {
			p = if (previewing(&a)) pv_frame(&a, pv_side(&a), &a.ecv, cur(&a), dt)
				else view_frame(&a.v, &a.ecv, &cur(&a).ed, &a.th, now_ns, idle);
			if (split_live(&a)) {
				let ocv = pane_canvas(&a, !a.right);
				const rendered = pv_shows(&a, 1 - pv_side(&a), &a.docs[a.other]);
				const q = if (rendered) pv_frame(&a, 1 - pv_side(&a), &ocv, &a.docs[a.other], dt)
					else view_frame(&a.v2, &ocv, &a.docs[a.other].ed, &a.th, now_ns, idle);
				// the pane without focus is dimmed a little, the divider is a thin line.
				// A preview is there to be read, so it stays bright.
				if (!rendered) fill(ren, ocv.ox, ocv.oy, ocv.w, ocv.h, a.th.bg, 0.3f32);
				const mid = if (a.right) ocv.ox + ocv.w else a.ecv.ox + a.ecv.w;
				const grip = a.split_drag || over_divider(&a, a.u.mx, a.u.my);
				fill(ren, mid, ecv.oy, 2.0f32 * a.scale, ecv.h,
					if (grip) a.th.accent else mix(a.th.bg, a.th.fg, 0.25f32), 1.0f32);
				p.animating = p.animating || q.animating;
				if (q.wake_ms != 0 && (p.wake_ms == 0 || q.wake_ms < p.wake_ms)) {
					p.wake_ms = q.wake_ms;
				};
			};
			if (a.greet.sticky && (len(a.docs) > 1 || len(cur(&a).path) > 0 || cur(&a).ed.buf.length > 0)) {
				greet_dismiss(&a.greet);
			};
			if (!a.th.retro && !previewing(&a)) {
				const g = greet_draw(&a.greet, &a.u, &a.ecv, &a.th, idle);
				if (g == 1) {
					p.animating = true;
				} else if (g > 1 && (p.wake_ms == 0 || p.wake_ms > g)) {
					p.wake_ms = g;
				};
			};
		};
		if (!p.animating && (lsp_wait || git_wait || len(a.l.clients) > 0)) {
			const lim: u32 = if (lsp_wait || git_wait) 50 else 120;
			if (p.wake_ms == 0 || p.wake_ms > lim) {
				p.wake_ms = lim;
			};
		};
		for (let w .. [index_wake, verify_wake]) {
			if (w > 0 && !p.animating && (p.wake_ms == 0 || p.wake_ms > w)) {
				p.wake_ms = w;
			};
		};
		const fw = feed_wake(&a);
		if (fw > 0 && !p.animating && (p.wake_ms == 0 || p.wake_ms > fw)) {
			p.wake_ms = fw;
		};
		if (roll_tick(&a) && !p.animating && (p.wake_ms == 0 || p.wake_ms > 200)) {
			p.wake_ms = 200;
		};
		if (tpanel_poll(&a.term)) {
			p.animating = true;
		};
		bpanel_draw(&a, &full, &a.th, lay, bp_h, term_h);
		if (bpanel_busy(&a.bp)) {
			p.animating = true;
		};
		tpanel_draw(&a, &full, &a.th, lay, term_h);
		if (tpanel_busy(&a.term)) {
			p.animating = true;
		} else if (a.term.open && a.term.running && !p.animating) {
			// the shell can print at any time, so look at it often while the panel is open
			const fast = sdl_get_ticks() < a.term.fast_until;
			if (p.wake_ms == 0 || p.wake_ms > 33 || fast) {
				p.wake_ms = if (fast) 4 else 33;
			};
		};
		ui_busy = ui_draw(&a.u, &full, &a.th, a.v.mascot, a.v.mascot_aspect, idle);
		if (!previewing(&a)) {
			lsp_draw(&a, &full, &a.th);
			git_draw(&a, &full, &a.th);
		};
		pv_draw_chips(&a, &full, &a.th);
		const pet_wake = pet_draw(&a, &full, &a.th);
		activity_draw(&a, &full, &a.th);
		if (pet_wake == 1) {
			p.animating = true;
		} else if (pet_wake > 1 && !p.animating && (p.wake_ms == 0 || p.wake_ms > pet_wake: u32)) {
			p.wake_ms = pet_wake: u32;
		};
		if (!previewing(&a)) {
			grave_draw(&a, &full, &a.th);
		};
		// After drawing: the hit list of this frame is complete only now.
		let ck = ui_cursor_kind(&a.u);
		if (a.gv.active) {
			ck = graph_cursor(&a, ck);
		} else if (a.split_drag || (ck == CURSOR_TEXT && over_divider(&a, a.u.mx, a.u.my))) {
			ck = CURSOR_EW_RESIZE;
		} else if (ck == CURSOR_TEXT && (over_bars(&a) || pv_at(&a, a.u.mx) is size)) {
			ck = CURSOR_DEFAULT;
		};
		apply_cursor(&a, ck);
		sdl_render_present(ren);
	};

	save_session(&a);
	for (let i = 0z; i < len(a.docs); i += 1) {
		if (len(a.docs[i].path) > 0) {
			session::backup_remove(a.docs[i].path);
		};
	};
	session::recent_finish(&a.recent);
	greet_finish(&a.greet);
	tpanel_finish(&a.term);
	bpanel_finish(&a.bp);
	builder::finish(&a.feed);
	free(a.feed_url);
	free(a.trusted);
	free(a.del_title);
	free(a.rfind);
	free(a.rwith);
	grave_finish(&a.grave);
	lsp_finish(&a.l);
	git_finish(&a);
	edit_close(&a, true);
	free(shown_path);
	petui_finish(&a.pet);
	trustui_finish(&a.tr);
	gview_finish(&a.gv);
	ui_finish(&a.u);
	view_finish(&a.v);
	view_finish(&a.v2);
	pv_finish(&a);
	close_font(a.efont);
	close_font(a.font);
	for (let i = 0z; i < len(a.docs); i += 1) {
		editor::finish(&a.docs[i].ed);
		if (len(a.docs[i].path) > 0) {
			free(a.docs[i].path);
		};
	};
	free(a.docs);
	if (len(a.root) > 0) {
		free(a.root);
	};
	if (len(a.target) > 0) {
		free(a.target);
	};
	project::free_hits(a.found);
	if (len(a.theme_was) > 0) {
		free(a.theme_was);
	};
};
