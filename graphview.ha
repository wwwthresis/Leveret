// Graph mode: the project as an infinite canvas of cards (functions and types) with arrows between
// users and used code.

use anim;
use buffer;
use bytes;
use editor;
use fmt;
use fs;
use graph;
use math;
use os;
use paths;
use sort;
use strings;
use syntax;
use theme;

def NLINES: size = 7;
def MAX_FILES: size = 300;
def MAX_FILE_BYTES: size = 400000;
def MIN_ZOOM: f32 = 0.08f32;
def MAX_ZOOM: f32 = 2.5f32;
def ROW_SLOTS: size = 1024;

type drag_kind = enum {
	NONE,
	PAN,
	NODE,
	TEXT,
};

// What a card shows when it is not being edited.
type card = struct {
	lines: [][]u8,
	// Number of source lines that are not shown.
	more: size,
	w: f32,
	h: f32,
};

type gview = struct {
	active: bool,
	built: bool,
	g: graph::graph,
	cards: []card,
	root: str,

	// Camera: the world point at the center of the area, and the zoom.
	cx: f32,
	cy: f32,
	zoom: f32,
	tcx: f32,
	tcy: f32,
	tzoom: f32,

	// Area of the graph on the screen (the editor rectangle).
	ax: f32,
	ay: f32,
	aw: f32,
	ah: f32,

	// While the layout settles the camera keeps the whole graph in view, until the user moves it.
	autofit: bool,
	// Focus mode: only the selected node and its neighbours are shown.
	focused: bool,
	drag: drag_kind,
	drag_node: size,
	grab_x: f32,
	grab_y: f32,
	last_x: f32,
	last_y: f32,
	moved: bool,
	has_sel: bool,
	sel: size,
	has_hover: bool,
	hover: size,

	// Helper view: its row cache holds the small text of the cards.
	pv: view,
	gfont: *opaque,
	g_lh: f32,

	// Node editor.
	editing: bool,
	edit_node: size,
	edit_path: str,
	edit_name: str,
	ex: f32,
	ed: editor::editor,
	edv: view,
	edcv: canvas,

	// Edge geometry, reused every frame.
	ev: []vertex,
	eidx: []int,
	scale: f32,
};

fn gview_new(font: *opaque, scale: f32) gview = {
	let pv = view_new();
	fit_rows(&pv, ROW_SLOTS);
	let edv = view_new();
	edv.pad_x = 10.0f32;
	edv.pad_y = 8.0f32;
	return gview {
		active = false,
		built = false,
		g = graph::new(),
		cards = [],
		root = "",
		cx = 0.0f32,
		cy = 0.0f32,
		zoom = 1.0f32,
		tcx = 0.0f32,
		tcy = 0.0f32,
		tzoom = 1.0f32,
		ax = 0.0f32,
		ay = 0.0f32,
		aw = 100.0f32,
		ah = 100.0f32,
		autofit = true,
		focused = false,
		drag = drag_kind::NONE,
		drag_node = 0,
		grab_x = 0.0f32,
		grab_y = 0.0f32,
		last_x = 0.0f32,
		last_y = 0.0f32,
		moved = false,
		has_sel = false,
		sel = 0,
		has_hover = false,
		hover = 0,
		pv = pv,
		gfont = font,
		g_lh = ttf_get_font_line_skip(font): f32,
		editing = false,
		edit_node = 0,
		edit_path = "",
		edit_name = "",
		ex = 0.0f32,
		ed = editor::new(buffer::new()),
		edv = edv,
		edcv = canvas {
			ren = null: *opaque, font = font, ox = 0.0f32, oy = 0.0f32, w = 0.0f32, h = 0.0f32,
			lh = 0.0f32, scale = scale,
		},
		ev = [],
		eidx = [],
		scale = scale,
	};
};

fn free_cards(gv: *gview) void = {
	for (let i = 0z; i < len(gv.cards); i += 1) {
		for (let j = 0z; j < len(gv.cards[i].lines); j += 1) {
			free(gv.cards[i].lines[j]);
		};
		free(gv.cards[i].lines);
	};
	delete(gv.cards[..]);
};

fn gview_finish(gv: *gview) void = {
	free_cards(gv);
	free(gv.cards);
	graph::finish(&gv.g);
	view_finish(&gv.pv);
	view_finish(&gv.edv);
	editor::finish(&gv.ed);
	ttf_close_font(gv.gfont);
	free(gv.ev);
	free(gv.eidx);
	if (len(gv.root) > 0) {
		free(gv.root);
	};
	if (len(gv.edit_path) > 0) {
		free(gv.edit_path);
	};
	if (len(gv.edit_name) > 0) {
		free(gv.edit_name);
	};
};

// ---- building the graph ----

fn supported(path: str) bool = {
	switch (syntax::name(syntax::detect(path))) {
	case "Hare", "Rust", "Go", "Python", "JavaScript", "TypeScript", "C", "C++", "Java", "Lua", "Shell" =>
		return true;
	case =>
		return false;
	};
};

fn skip_dir(name: str) bool = {
	switch (name) {
	case "node_modules", "target", "build", "dist", "vendor", "__pycache__", "out", "venv", "third_party" =>
		return true;
	case =>
		return strings::hasprefix(name, ".");
	};
};

fn cmp_str(a: const *opaque, b: const *opaque) int = {
	const x = *(a: *str);
	const y = *(b: *str);
	return strings::compare(x, y);
};

// Appends the paths of the supported source files under dir (sorted, depth-limited).
fn collect(dir: str, depth: size, out: *[]str) void = {
	if (depth > 8 || len(*out) >= MAX_FILES) {
		return;
	};
	const it = match (os::iter(dir)) {
	case let it: *fs::iterator =>
		yield it;
	case fs::error =>
		return;
	};
	defer fs::finish(it);
	let names: []str = [];
	defer {
		for (let i = 0z; i < len(names); i += 1) {
			free(names[i]);
		};
		free(names);
	};
	for (true) {
		const d = match (fs::next(it)) {
		case let d: fs::dirent =>
			yield d;
		case done =>
			break;
		case fs::error =>
			break;
		};
		if (skip_dir(d.name)) {
			continue;
		};
		append(names, strings::dup(d.name)!)!;
	};
	sort::sort(names, size(str), &cmp_str)!;
	for (let i = 0z; i < len(names); i += 1) {
		if (len(*out) >= MAX_FILES) {
			return;
		};
		const p = strings::concat(dir, "/", names[i])!;
		match (os::stat(p)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode)) {
				collect(p, depth + 1, out);
				free(p);
			} else if (supported(p)) {
				let lst = *out;
				append(lst, p)!;
				*out = lst;
			} else {
				free(p);
			};
		case fs::error =>
			free(p);
		};
	};
};

fn source_of(a: *app, path: str) ([]u8 | void) = {
	const di = find_doc(a, path);
	if (di < len(a.docs)) {
		return buffer::to_bytes(&a.docs[di].ed.buf);
	};
	return read_file(path);
};

// Cards: a few lines of code from every node, dedented, and the card size.
fn build_cards(gv: *gview) void = {
	free_cards(gv);
	const s = gv.scale;
	const hh = gv.g_lh + 12.0f32 * s;
	for (let i = 0z; i < len(gv.g.nodes); i += 1) {
		const text = graph::node_text(&gv.g, i);
		// Split into lines, skip leading blank lines.
		let all: [][]u8 = [];
		defer free(all);
		let ls = 0z;
		for (let p = 0z; p <= len(text); p += 1) {
			if (p == len(text) || text[p] == 10) {
				let e = p;
				if (e > ls && text[e - 1] == 13) {
					e -= 1;
				};
				append(all, text[ls..e])!;
				ls = p + 1;
			};
		};
		let shown = all;
		let more = 0z;
		if (len(shown) > NLINES) {
			more = len(shown) - NLINES;
			shown = shown[..NLINES];
		};
		// Common indentation of the shown lines.
		let ind = 10000z;
		for (let j = 0z; j < len(shown); j += 1) {
			let k = 0z;
			for (k < len(shown[j]) && (shown[j][k] == 32 || shown[j][k] == 9)) {
				k += 1;
			};
			if (k < len(shown[j]) && k < ind) {
				ind = k;
			};
		};
		if (ind == 10000) {
			ind = 0;
		};
		let lines: [][]u8 = [];
		let maxw = 0.0f32;
		for (let j = 0z; j < len(shown); j += 1) {
			let line = shown[j];
			let cut = 0z;
			for (cut < ind && cut < len(line) && (line[cut] == 32 || line[cut] == 9)) {
				cut += 1;
			};
			line = line[cut..];
			let out: []u8 = [];
			for (let k = 0z; k < len(line) && len(out) < 96; k += 1) {
				if (line[k] == 9) {
					append(out, [32u8, 32u8, 32u8, 32u8]...)!;
				} else {
					append(out, line[k])!;
				};
			};
			// Do not cut a UTF-8 sequence in half.
			for (len(out) > 0 && (out[len(out) - 1] & 0xC0) == 0x80) {
				delete(out[len(out) - 1]);
			};
			const w = text_width(gv.gfont, out);
			if (w > maxw) {
				maxw = w;
			};
			append(lines, out)!;
		};
		let rows = len(lines);
		if (more > 0) {
			rows += 1;
		};
		let w = maxw + 28.0f32 * s;
		const name_w = text_width(gv.gfont, strings::toutf8(gv.g.nodes[i].name)) + 90.0f32 * s;
		if (w < name_w) {
			w = name_w;
		};
		if (w < 220.0f32 * s) {
			w = 220.0f32 * s;
		};
		if (w > 460.0f32 * s) {
			w = 460.0f32 * s;
		};
		const h = hh + 6.0f32 * s + (rows: f32) * gv.g_lh + 10.0f32 * s;
		append(gv.cards, card { lines = lines, more = more, w = w, h = h })!;
		gv.g.nodes[i].w = w;
		gv.g.nodes[i].h = h;
	};
};

fn fit_camera(gv: *gview) void = {
	const (x0, y0, x1, y1) = graph::bounds(&gv.g);
	const bw = x1 - x0 + 200.0f32 * gv.scale;
	const bh = y1 - y0 + 200.0f32 * gv.scale;
	let z = gv.aw / bw;
	if (gv.ah / bh < z) {
		z = gv.ah / bh;
	};
	if (z > 1.0f32) {
		z = 1.0f32;
	};
	if (z < MIN_ZOOM) {
		z = MIN_ZOOM;
	};
	gv.tzoom = z;
	gv.tcx = (x0 + x1) / 2.0f32;
	gv.tcy = (y0 + y1) / 2.0f32;
};

// Scans the project and builds the graph from scratch.
fn graph_build(a: *app) void = {
	const gv = &a.gv;
	edit_close(a, true);
	graph::finish(&gv.g);
	gv.g = graph::new();
	gv.has_sel = false;
	gv.has_hover = false;
	gv.focused = false;

	let root = a.root;
	if (len(root) == 0 && len(cur(a).path) > 0) {
		root = paths::dirname(cur(a).path);
	};
	if (len(gv.root) > 0) {
		free(gv.root);
	};
	gv.root = strings::dup(root)!;

	let files: []str = [];
	defer {
		for (let i = 0z; i < len(files); i += 1) {
			free(files[i]);
		};
		free(files);
	};
	if (len(root) > 0) {
		collect(root, 0, &files);
	};
	// Open documents that are outside the scanned folder.
	for (let i = 0z; i < len(a.docs); i += 1) {
		const p = a.docs[i].path;
		if (len(p) == 0 || !supported(p)) {
			continue;
		};
		let have = false;
		for (let j = 0z; j < len(files); j += 1) {
			if (files[j] == p) {
				have = true;
			};
		};
		if (!have) {
			append(files, strings::dup(p)!)!;
		};
	};
	for (let i = 0z; i < len(files); i += 1) {
		match (source_of(a, files[i])) {
		case let src: []u8 =>
			if (len(src) <= MAX_FILE_BYTES) {
				graph::add_file(&gv.g, files[i], src);
			};
			free(src);
		case void => void;
		};
	};
	graph::link(&gv.g);
	build_cards(gv);
	graph::place_new(&gv.g);
	// Let the layout settle before the first frame.
	graph::step(&gv.g, 30);
	gv.built = true;
	gv.autofit = true;
	fit_camera(gv);
	gv.cx = gv.tcx;
	gv.cy = gv.tcy;
	gv.zoom = gv.tzoom;
};

// Brings the graph up to date with the open documents (their unsaved edits count).
fn graph_sync(a: *app) void = {
	const gv = &a.gv;
	let changed = false;
	for (let i = 0z; i < len(gv.g.files); i += 1) {
		const di = find_doc(a, gv.g.files[i].path);
		if (di >= len(a.docs)) {
			continue;
		};
		const now = buffer::to_bytes(&a.docs[di].ed.buf);
		defer free(now);
		if (!bytes::equal(now, gv.g.files[i].src)) {
			graph::reindex_file(&gv.g, i, now);
			changed = true;
		};
	};
	if (changed) {
		gv.has_sel = false;
		gv.has_hover = false;
		build_cards(gv);
	};
};

fn graph_enter(a: *app) void = {
	const gv = &a.gv;
	if (!gv.built) {
		graph_build(a);
	} else {
		graph_sync(a);
	};
	gv.active = true;
	a.u.graph_on = true;
	graph::reheat(&gv.g);
};

fn graph_leave(a: *app) void = {
	edit_close(a, true);
	a.gv.active = false;
	a.u.graph_on = false;
	a.gv.drag = drag_kind::NONE;
};

// ---- coordinates ----

fn to_sx(gv: *gview, wx: f32) f32 = gv.ax + gv.aw / 2.0f32 + (wx - gv.cx) * gv.zoom;

fn to_sy(gv: *gview, wy: f32) f32 = gv.ay + gv.ah / 2.0f32 + (wy - gv.cy) * gv.zoom;

fn to_wx(gv: *gview, sx: f32) f32 = (sx - gv.ax - gv.aw / 2.0f32) / gv.zoom + gv.cx;

fn to_wy(gv: *gview, sy: f32) f32 = (sy - gv.ay - gv.ah / 2.0f32) / gv.zoom + gv.cy;

fn in_area(gv: *gview, x: f32, y: f32) bool =
	x >= gv.ax && x < gv.ax + gv.aw && y >= gv.ay && y < gv.ay + gv.ah;

// The card under a screen point (the topmost one), if any.
fn card_at(gv: *gview, sx: f32, sy: f32) (size | void) = {
	const wx = to_wx(gv, sx);
	const wy = to_wy(gv, sy);
	// The selected / edited card is drawn last, so it is topmost.
	if (gv.has_sel) {
		const n = &gv.g.nodes[gv.sel];
		if (wx >= n.x - n.w / 2.0f32 && wx < n.x + n.w / 2.0f32 && wy >= n.y - n.h / 2.0f32 && wy < n.y + n.h / 2.0f32) {
			return gv.sel;
		};
	};
	for (let i = len(gv.g.nodes); i > 0; i -= 1) {
		const n = &gv.g.nodes[i - 1];
		if (n.hidden) {
			continue;
		};
		if (wx >= n.x - n.w / 2.0f32 && wx < n.x + n.w / 2.0f32 && wy >= n.y - n.h / 2.0f32 && wy < n.y + n.h / 2.0f32) {
			return i - 1;
		};
	};
	return;
};
