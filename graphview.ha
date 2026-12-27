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
use types::c;

def NLINES: size = 7;
def MAX_FILES: size = 4000;
def MAX_FILE_BYTES: size = 400000;
def MIN_ZOOM: f32 = 0.02f32;
def MAX_ZOOM: f32 = 2.5f32;
def ROW_SLOTS: size = 4096;
// Time for building new row textures in one frame; the rest waits for the next frames.
def ROW_BUDGET_NS: u64 = 5000000;
// Row keys of the "fn" and "type" tags, shared by all cards.
def KIND_KEY: size = 7000000;
// Below this zoom cards are not drawn at all: only file frames, names and links between files.
def CARD_ZOOM: f32 = 0.1f32;
// From this zoom on the code of the cards is real text; below it is drawn as bars.
def TEXT_ZOOM: f32 = 0.42f32;
// Up to this many cards on the screen all their links are drawn; otherwise only the links of the
// selected card and arrows between files.
def DETAIL_CARDS: size = 60;
// With more cards than this on the screen a line of code is one bar instead of a bar per word.
def RUN_CARDS: size = 1200;
// The glyph atlas: pages of PAGE_CHARS characters, two for ASCII and two for Cyrillic.
def NPAGE: size = 4;
def PAGE_CHARS: size = 48;

// How the code of the cards is shown at the current zoom.
type code_lod = enum {
	BOX,
	LINES,
	RUNS,
	TEXT,
};

type drag_kind = enum {
	NONE,
	PAN,
	NODE,
	FILE,
	TEXT,
};

// A piece of a preview line in one color, without spaces.
type run = struct {
	line: u8,
	kind: u8,
	// Bytes [from, to) of the line.
	from: u16,
	to: u16,
	// Pixels from the start of the line, at zoom 1.
	x0: f32,
	x1: f32,
};

// Geometry of one draw call. The slices stay at their capacity; nv and ni are the used parts.
type batch = struct {
	v: []vertex,
	i: []int,
	nv: size,
	ni: size,
};

// A texture with a row of characters (white, spaces in between), and where each one is.
type gpage = struct {
	first: u32,
	count: size,
	tex: nullable *opaque,
	tried: bool,
	w: f32,
	h: f32,
	x: [PAGE_CHARS]f32,
	adv: [PAGE_CHARS]f32,
	b: batch,
};

// What a card shows when it is not being edited.
type card = struct {
	lines: [][]u8,
	// Colored pieces of the lines, made when the card is first drawn close enough.
	runs: []run,
	lexed: bool,
	// The atlas has every character of the lines.
	fast: bool,
	// Where the text of each line starts and ends, at zoom 1.
	lx0: [NLINES]f32,
	lx1: [NLINES]f32,
	// Number of source lines that are not shown.
	more: size,
	// "file.ha:12" and "... 5 more lines", built once.
	label: str,
	more_msg: str,
	w: f32,
	h: f32,
};

// A file frame as it was drawn in the last frame (screen coordinates for hit tests).
type gbox = struct {
	shown: bool,
	x0: f32,
	y0: f32,
	x1: f32,
	y1: f32,
};

type frame = struct {
	shown: bool,
	// World box (with padding).
	x0: f32,
	y0: f32,
	x1: f32,
	y1: f32,
	// Screen box of the draggable title strip.
	hx0: f32,
	hy0: f32,
	hx1: f32,
	hy1: f32,
	count: size,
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
	// Cards and frames take their color from the file instead of the kind of the symbol.
	color_file: bool,
	// A selected file frame (click on its title).
	has_fsel: bool,
	fsel: size,
	fcolors: []theme::rgb,
	groups: []gbox,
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

	frames: []frame,
	near: []bool,
	vis: []size,
	drag_file: size,
	dragged: bool,
	// Text geometry, reused every frame.
	tv: []vertex,
	ti: []int,
	// Glyph atlas, the width of a space in it, and the boxes and bars of the cards.
	pages: [NPAGE]gpage,
	sp: f32,
	measured: bool,
	sb: batch,
	// Performance counters (LEVERET_PERF=1 prints them).
	perf: bool,
	perf_n: size,
	perf_ns: u64,
	created: size,
	// Frame counter, time spent on new rows in this frame, and whether some had to wait.
	tick: size,
	row_ns: u64,
	row_wait: bool,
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
		aw = 1000.0f32,
		ah = 620.0f32,
		autofit = true,
		color_file = false,
		has_fsel = false,
		fsel = 0,
		fcolors = [],
		groups = [],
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
		frames = [],
		near = [],
		vis = [],
		drag_file = 0,
		dragged = false,
		tv = [],
		ti = [],
		pages = [page_new(0x21, 48), page_new(0x51, 46), page_new(0x400, 48), page_new(0x430, 48)],
		sp = 0.0f32,
		measured = false,
		sb = batch { v = [], i = [], nv = 0, ni = 0 },
		perf = os::getenv("LEVERET_PERF") is str,
		perf_n = 0,
		perf_ns = 0,
		created = 0,
		tick = 0,
		row_ns = 0,
		row_wait = false,
		scale = scale,
	};
};

fn free_cards(gv: *gview) void = {
	for (let i = 0z; i < len(gv.cards); i += 1) {
		for (let j = 0z; j < len(gv.cards[i].lines); j += 1) {
			free(gv.cards[i].lines[j]);
		};
		free(gv.cards[i].lines);
		free(gv.cards[i].runs);
		free(gv.cards[i].label);
		free(gv.cards[i].more_msg);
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
	close_font(gv.gfont);
	free(gv.ev);
	free(gv.eidx);
	free(gv.frames);
	free(gv.fcolors);
	free(gv.groups);
	free(gv.near);
	free(gv.vis);
	free(gv.tv);
	free(gv.ti);
	atlas_drop(gv);
	for (let i = 0z; i < NPAGE; i += 1) {
		free(gv.pages[i].b.v);
		free(gv.pages[i].b.i);
	};
	free(gv.sb.v);
	free(gv.sb.i);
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
	atlas_measure(gv);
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
		let fast = true;
		let lx0: [NLINES]f32 = [0.0f32...];
		let lx1: [NLINES]f32 = [0.0f32...];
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
			if (len(out) >= 96) {
				for (len(out) > 0 && (out[len(out) - 1] & 0xC0) == 0x80) {
					delete(out[len(out) - 1]);
				};
				if (len(out) > 0 && out[len(out) - 1] >= 0xC0) {
					delete(out[len(out) - 1]);
				};
			};
			const w = match (awidth(gv, out)) {
			case let w: f32 =>
				yield w;
			case void =>
				fast = false;
				yield text_width(gv.gfont, out);
			};
			if (w > maxw) {
				maxw = w;
			};
			let lead = 0z;
			for (lead < len(out) && out[lead] == 32) {
				lead += 1;
			};
			if (lead < len(out)) {
				lx0[j] = (lead: f32) * gv.sp;
				lx1[j] = w;
			};
			append(lines, out)!;
		};
		let rows = len(lines);
		if (more > 0) {
			rows += 1;
		};
		let w = maxw + 28.0f32 * s;
		const name_w = twidth(gv, strings::toutf8(gv.g.nodes[i].name)) + 90.0f32 * s;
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
		const label = fmt::asprintf("{}:{}", paths::basename(gv.g.files[gv.g.nodes[i].file].path), gv.g.nodes[i].line + 1)!;
		const more_msg = fmt::asprintf("... {} more lines", more)!;
		append(gv.cards, card {
			lines = lines, runs = [], lexed = false, fast = fast, lx0 = lx0, lx1 = lx1,
			more = more, label = label, more_msg = more_msg, w = w, h = h,
		})!;
		gv.g.nodes[i].w = w;
		gv.g.nodes[i].h = h;
	};
};

fn gview_resize(gv: *gview) void = {
	build_cards(gv);
	graph::refresh(&gv.g);
};

fn fit_camera(gv: *gview) void = {
	const (x0, y0b, x1, y1) = graph::bounds(&gv.g);
	const y0 = y0b - 300.0f32 * gv.scale;
	// The buttons at the top cover a strip of the area.
	const top = 96.0f32 * gv.scale;
	const bw = x1 - x0 + 160.0f32 * gv.scale;
	const bh = y1 - y0 + 160.0f32 * gv.scale;
	let z = gv.aw / bw;
	if ((gv.ah - top) / bh < z) {
		z = (gv.ah - top) / bh;
	};
	if (z > 1.0f32) {
		z = 1.0f32;
	};
	if (z < MIN_ZOOM) {
		z = MIN_ZOOM;
	};
	gv.tzoom = z;
	gv.tcx = (x0 + x1) / 2.0f32;
	gv.tcy = (y0 + y1) / 2.0f32 - top / 2.0f32 / z;
};

// Scans the project and builds the graph from scratch.
fn graph_build(a: *app) void = {
	const gv = &a.gv;
	edit_close(a, true);
	graph::finish(&gv.g);
	// Filters and layout choices survive a rebuild.
	const keep_tests = gv.g.hide_tests;
	const keep_kinds = gv.g.kinds;
	const keep_folders = gv.g.by_folders;
	gv.g = graph::new();
	gv.g.hide_tests = keep_tests;
	gv.g.kinds = keep_kinds;
	gv.g.by_folders = keep_folders;
	gv.g.aspect = 1.7f32 * gv.aw / gv.ah;
	gv.has_fsel = false;
	gv.has_sel = false;
	gv.has_hover = false;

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
	// Filters, folder layout; the link layout is settled before the first frame.
	graph::refresh(&gv.g);
	graph::step_timed(&gv.g, 600, 150);
	gv.built = true;
	gv.autofit = true;
	fit_camera(gv);
	gv.cx = gv.tcx;
	gv.cy = gv.tcy;
	gv.zoom = gv.tzoom;
	// Debug: LEVERET_GZOOM=0.7 starts zoomed in on one of the files.
	match (os::getenv("LEVERET_GZOOM")) {
	case let zs: str =>
		compute_frames(gv);
		const fi = if (len(gv.frames) > 4) 4z else 0z;
		if (len(gv.frames) > 0 && gv.frames[fi].shown) {
			gv.autofit = false;
			gv.zoom = if (zs == "1") 1.0f32 else 0.7f32;
			gv.tzoom = gv.zoom;
			gv.cx = (gv.frames[fi].x0 + gv.frames[fi].x1) / 2.0f32;
			gv.cy = gv.frames[fi].y0 + 400.0f32;
			gv.tcx = gv.cx;
			gv.tcy = gv.cy;
		};
	case => void;
	};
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
	if (gv.ah > 1.0f32) {
		gv.g.aspect = 1.7f32 * gv.aw / gv.ah;
	};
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
	if (gv.zoom < CARD_ZOOM) {
		return;
	};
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

// ---- text rows (small text of the cards) ----

// A cached row texture for `text`; key identifies the place (node and line) it belongs to.
// null when the row has to wait: this frame already spent its time on new rows, or every
// slot it could take is in use on the screen.
fn grow(gv: *gview, ren: *opaque, key: size, text: []u8, lang: *const syntax::lang) nullable *row_cache = {
	const base = (key * 40503z + 12345z) % ROW_SLOTS;
	let victim = base;
	let oldest = 0z;
	for (let k = 0z; k < 12; k += 1) {
		const sl = (base + k) % ROW_SLOTS;
		const r = &gv.pv.rows[sl];
		if (r.valid && r.line == key && bytes::equal(r.text, text)) {
			r.stamp = gv.tick;
			return r;
		};
		const age = if (r.valid) r.stamp else 0z;
		if (k == 0 || age < oldest) {
			victim = sl;
			oldest = age;
		};
	};
	if (oldest == gv.tick) {
		return null;
	};
	if (gv.row_ns > ROW_BUDGET_NS) {
		gv.row_wait = true;
		return null;
	};
	const t0 = sdl_get_ticks_ns();
	gv.created += 1;
	gv.pv.lang = lang;
	refresh_row(&gv.pv, ren, gv.gfont, victim, key, text, 0);
	gv.pv.rows[victim].stamp = gv.tick;
	gv.row_ns += sdl_get_ticks_ns() - t0;
	return &gv.pv.rows[victim];
};

// Draws a row scaled by z in ONE draw call (a quad per colored piece, the color is in the
// vertices); at most max_w pixels wide. col overrides the syntax colors if given.
fn draw_row_z(
	gv: *gview, ren: *opaque, th: *theme::theme, row: *row_cache,
	x: f32, y: f32, z: f32, max_w: f32, alpha: f32, col: nullable *theme::rgb,
) void = {
	const t = match (row.tex) {
	case let t: *opaque =>
		yield t;
	case null =>
		return;
	};
	const limit = max_w / z;
	sdl_set_texture_color_mod(t, 255, 255, 255);
	sdl_set_texture_alpha_mod(t, 255);
	delete(gv.tv[..]);
	delete(gv.ti[..]);
	const n = if (len(row.spans) == 0) 1z else len(row.spans);
	for (let i = 0z; i < n; i += 1) {
		let x0 = 0.0f32;
		let x1 = row.w;
		let c = th.fg;
		if (len(row.spans) > 0) {
			x0 = row.spans[i].x0;
			x1 = row.spans[i].x1;
			c = kind_color(th, row.spans[i].kind);
		};
		match (col) {
		case let o: *theme::rgb =>
			c = *o;
		case null => void;
		};
		if (x1 > limit) {
			x1 = limit;
		};
		if (x1 <= x0) {
			continue;
		};
		const base = len(gv.tv): int;
		const r = (c.r: f32) / 255.0f32;
		const gg = (c.g: f32) / 255.0f32;
		const b = (c.b: f32) / 255.0f32;
		const u0 = x0 / row.w;
		const u1 = x1 / row.w;
		const xa = x + x0 * z;
		const xb = x + x1 * z;
		const yb = y + row.h * z;
		append(gv.tv, vertex { x = xa, y = y, r = r, g = gg, b = b, a = alpha, tu = u0, tv = 0.0f32 })!;
		append(gv.tv, vertex { x = xb, y = y, r = r, g = gg, b = b, a = alpha, tu = u1, tv = 0.0f32 })!;
		append(gv.tv, vertex { x = xb, y = yb, r = r, g = gg, b = b, a = alpha, tu = u1, tv = 1.0f32 })!;
		append(gv.tv, vertex { x = xa, y = yb, r = r, g = gg, b = b, a = alpha, tu = u0, tv = 1.0f32 })!;
		append(gv.ti, [base, base + 1, base + 2, base, base + 2, base + 3]...)!;
	};
	if (len(gv.tv) > 0) {
		sdl_render_geometry(ren, t, &gv.tv[0], len(gv.tv): int, &gv.ti[0], len(gv.ti): int);
	};
};

// ---- batches ----

fn batch_room(b: *batch, nv: size, ni: size) void = {
	if (b.nv + nv > len(b.v)) {
		let n = len(b.v) * 2;
		if (n < b.nv + nv + 1024) {
			n = b.nv + nv + 1024;
		};
		const zero = vertex {
			x = 0.0f32, y = 0.0f32, r = 0.0f32, g = 0.0f32, b = 0.0f32, a = 0.0f32,
			tu = 0.0f32, tv = 0.0f32,
		};
		let nb: []vertex = alloc([zero...], n)!;
		for (let k = 0z; k < b.nv; k += 1) {
			nb[k] = b.v[k];
		};
		free(b.v);
		b.v = nb;
	};
	if (b.ni + ni > len(b.i)) {
		let n = len(b.i) * 2;
		if (n < b.ni + ni + 1536) {
			n = b.ni + ni + 1536;
		};
		let nb: []int = alloc([0...], n)!;
		for (let k = 0z; k < b.ni; k += 1) {
			nb[k] = b.i[k];
		};
		free(b.i);
		b.i = nb;
	};
};

// A quad with its color in the vertices; u0..u1 is the piece of the texture, if there is one.
fn bquad(
	b: *batch, x0: f32, y0: f32, x1: f32, y1: f32, u0: f32, u1: f32,
	r: f32, g: f32, bl: f32, a: f32,
) void = {
	batch_room(b, 4, 6);
	const n = b.nv;
	b.v[n] = vertex { x = x0, y = y0, r = r, g = g, b = bl, a = a, tu = u0, tv = 0.0f32 };
	b.v[n + 1] = vertex { x = x1, y = y0, r = r, g = g, b = bl, a = a, tu = u1, tv = 0.0f32 };
	b.v[n + 2] = vertex { x = x1, y = y1, r = r, g = g, b = bl, a = a, tu = u1, tv = 1.0f32 };
	b.v[n + 3] = vertex { x = x0, y = y1, r = r, g = g, b = bl, a = a, tu = u0, tv = 1.0f32 };
	const k = n: int;
	const m = b.ni;
	b.i[m] = k;
	b.i[m + 1] = k + 1;
	b.i[m + 2] = k + 2;
	b.i[m + 3] = k;
	b.i[m + 4] = k + 2;
	b.i[m + 5] = k + 3;
	b.nv += 4;
	b.ni += 6;
};

fn brect(b: *batch, x: f32, y: f32, w: f32, h: f32, col: theme::rgb, a: f32) void = {
	if (w <= 0.0f32 || h <= 0.0f32 || a <= 0.0f32) {
		return;
	};
	bquad(b, x, y, x + w, y + h, 0.0f32, 0.0f32,
		(col.r: f32) / 255.0f32, (col.g: f32) / 255.0f32, (col.b: f32) / 255.0f32, a);
};

// rrect, but into a batch. Corners smaller than a pixel are left square.
fn brrect(b: *batch, retro: bool, x: f32, y: f32, w: f32, h: f32, r: f32, col: theme::rgb, a: f32) void = {
	if (w <= 0.0f32 || h <= 0.0f32 || a <= 0.0f32) {
		return;
	};
	let rad = r;
	if (rad > w / 2.0f32) {
		rad = w / 2.0f32;
	};
	if (rad > h / 2.0f32) {
		rad = h / 2.0f32;
	};
	const half = if (w < h) w / 2.0f32 else h / 2.0f32;
	if (rad < half - 0.5f32) {
		rad = rad * 0.3f32;
	};
	if (retro || rad < 1.0f32) {
		brect(b, x, y, w, h, col, a);
		return;
	};
	batch_room(b, 21, 60);
	const base = b.nv: int;
	const cr = (col.r: f32) / 255.0f32;
	const cg = (col.g: f32) / 255.0f32;
	const cb = (col.b: f32) / 255.0f32;
	let px: [21]f32 = [0.0f32...];
	let py: [21]f32 = [0.0f32...];
	px[0] = x + w / 2.0f32;
	py[0] = y + h / 2.0f32;
	for (let k = 0z; k < 5; k += 1) {
		px[1 + k] = x + rad - rad * ARC_C[k];
		py[1 + k] = y + rad - rad * ARC_S[k];
		px[6 + k] = x + w - rad + rad * ARC_S[k];
		py[6 + k] = y + rad - rad * ARC_C[k];
		px[11 + k] = x + w - rad + rad * ARC_C[k];
		py[11 + k] = y + h - rad + rad * ARC_S[k];
		px[16 + k] = x + rad - rad * ARC_S[k];
		py[16 + k] = y + h - rad + rad * ARC_C[k];
	};
	for (let k = 0z; k < 21; k += 1) {
		b.v[b.nv + k] = vertex {
			x = px[k], y = py[k], r = cr, g = cg, b = cb, a = a, tu = 0.0f32, tv = 0.0f32,
		};
	};
	for (let k = 0; k < 20; k += 1) {
		const m = b.ni + (k: size) * 3;
		b.i[m] = base;
		b.i[m + 1] = base + k + 1;
		b.i[m + 2] = base + (k + 1) % 20 + 1;
	};
	b.nv += 21;
	b.ni += 60;
};

fn bflush(b: *batch, ren: *opaque, tex: nullable *opaque) void = {
	if (b.ni > 0) {
		sdl_render_geometry(ren, tex, &b.v[0], b.nv: int, &b.i[0], b.ni: int);
	};
	b.nv = 0;
	b.ni = 0;
};

// ---- glyph atlas (text of all cards in a few draw calls) ----

fn page_new(first: u32, count: size) gpage = gpage {
	first = first,
	count = count,
	tex = null,
	tried = false,
	w = 0.0f32,
	h = 0.0f32,
	x = [0.0f32...],
	adv = [0.0f32...],
	b = batch { v = [], i = [], nv = 0, ni = 0 },
};

// The text a page is rendered from: its characters with a space around each, so that
// neighbours do not touch and no ligatures form.
fn page_text(pg: *gpage) []u8 = {
	let t: []u8 = [];
	append(t, 32u8)!;
	for (let k = 0z; k < pg.count; k += 1) {
		const cp = pg.first + k: u32;
		if (cp < 0x80) {
			append(t, cp: u8)!;
		} else {
			append(t, (0xC0 | (cp >> 6)): u8)!;
			append(t, (0x80 | (cp & 0x3F)): u8)!;
		};
		append(t, 32u8)!;
	};
	return t;
};

// Positions and advances of the characters; needs only the font.
fn atlas_measure(gv: *gview) void = {
	if (gv.measured) {
		return;
	};
	gv.measured = true;
	gv.sp = text_width(gv.gfont, strings::toutf8("        ")) / 8.0f32;
	for (let i = 0z; i < NPAGE; i += 1) {
		const pg = &gv.pages[i];
		const t = page_text(pg);
		defer free(t);
		let off = 1z;
		for (let k = 0z; k < pg.count; k += 1) {
			const n = if (pg.first + k: u32 < 0x80) 1z else 2z;
			pg.x[k] = text_width(gv.gfont, t[..off]);
			// eight in a row: fonts with fractional advances are measured exactly this way
			let rep: [16]u8 = [0...];
			for (let j = 0z; j < 8 * n; j += 1) {
				rep[j] = t[off + j % n];
			};
			pg.adv[k] = text_width(gv.gfont, rep[..8 * n]) / 8.0f32;
			off += n + 1;
		};
	};
};

fn page_load(gv: *gview, ren: *opaque, pg: *gpage) void = {
	if (pg.tex != null || pg.tried) {
		return;
	};
	pg.tried = true;
	const t = page_text(pg);
	defer free(t);
	const white = color { r = 255, g = 255, b = 255, a = 255 };
	match (ttf_render_text_blended(gv.gfont, &t[0]: *const c::char, len(t), white)) {
	case let s: *opaque =>
		pg.tex = sdl_create_texture_from_surface(ren, s);
		sdl_destroy_surface(s);
	case null => void;
	};
	match (pg.tex) {
	case let tx: *opaque =>
		sdl_get_texture_size(tx, &pg.w, &pg.h);
	case null => void;
	};
};

// The font changed.
fn atlas_drop(gv: *gview) void = {
	for (let i = 0z; i < NPAGE; i += 1) {
		match (gv.pages[i].tex) {
		case let t: *opaque =>
			sdl_destroy_texture(t);
		case null => void;
		};
		gv.pages[i].tex = null;
		gv.pages[i].tried = false;
	};
	gv.measured = false;
};

// Page, slot and length in bytes of the character at t[p]. Page NPAGE is a space; a length
// of 0 means the atlas does not have the character.
fn glyph_at(t: []u8, p: size) (size, size, size) = {
	const b = t[p];
	if (b == 32) {
		return (NPAGE, 0z, 1z);
	};
	if (b >= 0x21 && b <= 0x7E) {
		const k = (b - 0x21): size;
		return (k / PAGE_CHARS, k % PAGE_CHARS, 1z);
	};
	if ((b == 0xD0 || b == 0xD1) && p + 1 < len(t)) {
		const cp = (((b & 0x1F): size) << 6) | ((t[p + 1] & 0x3F): size);
		if (cp >= 0x400 && cp < 0x460) {
			const k = cp - 0x400;
			return (2 + k / PAGE_CHARS, k % PAGE_CHARS, 2z);
		};
	};
	return (NPAGE, 0z, 0z);
};

// Width of t at zoom 1, if the atlas has all of its characters.
fn awidth(gv: *gview, t: []u8) (f32 | void) = {
	let w = 0.0f32;
	let p = 0z;
	for (p < len(t)) {
		const (pg, k, n) = glyph_at(t, p);
		if (n == 0) {
			return;
		};
		w += if (pg == NPAGE) gv.sp else gv.pages[pg].adv[k];
		p += n;
	};
	return w;
};

fn twidth(gv: *gview, t: []u8) f32 = match (awidth(gv, t)) {
case let w: f32 =>
	yield w;
case void =>
	yield text_width(gv.gfont, t);
};

// Adds t to the page batches at zoom z; characters that would end past x_max are left out.
fn put_glyphs(gv: *gview, t: []u8, x: f32, y: f32, z: f32, x_max: f32, col: theme::rgb, a: f32) void = {
	const r = (col.r: f32) / 255.0f32;
	const g = (col.g: f32) / 255.0f32;
	const bl = (col.b: f32) / 255.0f32;
	const pad = gv.sp / 2.0f32;
	let px = x;
	let p = 0z;
	for (p < len(t)) {
		const (pi, k, n) = glyph_at(t, p);
		if (n == 0) {
			break;
		};
		p += n;
		if (pi == NPAGE) {
			px += gv.sp * z;
			continue;
		};
		const pg = &gv.pages[pi];
		const adv = pg.adv[k];
		if (px + adv * z > x_max + 0.5f32) {
			break;
		};
		if (pg.tex != null) {
			const gx = pg.x[k];
			bquad(&pg.b, px - pad * z, y, px + (adv + pad) * z, y + pg.h * z,
				(gx - pad) / pg.w, (gx + adv + pad) / pg.w, r, g, bl, a);
		};
		px += adv * z;
	};
};

fn flush_text(gv: *gview, ren: *opaque) void = {
	for (let i = 0z; i < NPAGE; i += 1) {
		bflush(&gv.pages[i].b, ren, gv.pages[i].tex);
	};
};

// Draws t at zoom z, at most max_w wide, and returns its full width on the screen. Text
// the atlas cannot draw goes through a row texture (key says which one).
fn gtext(
	gv: *gview, ren: *opaque, th: *theme::theme, key: size, t: []u8,
	x: f32, y: f32, z: f32, max_w: f32, col: theme::rgb, a: f32,
) f32 = {
	match (awidth(gv, t)) {
	case let w: f32 =>
		put_glyphs(gv, t, x, y, z, x + max_w, col, a);
		return w * z;
	case void => void;
	};
	// a row is drawn right away: the shapes collected so far must not end up on top of it
	bflush(&gv.sb, ren, null);
	match (grow(gv, ren, key, t, plain_lang())) {
	case let row: *row_cache =>
		let c = col;
		draw_row_z(gv, ren, th, row, x, y, z, max_w, a, &c);
		return row.w * z;
	case null =>
		return 0.0f32;
	};
};

// Width of t at zoom 1; 0 while its row texture is not there yet.
fn gmeasure(gv: *gview, ren: *opaque, key: size, t: []u8) f32 = {
	match (awidth(gv, t)) {
	case let w: f32 =>
		return w;
	case void => void;
	};
	match (grow(gv, ren, key, t, plain_lang())) {
	case let row: *row_cache =>
		return row.w;
	case null =>
		return 0.0f32;
	};
};

// Splits the code of a card into colored runs.
fn lex_card(gv: *gview, i: size) void = {
	const c = &gv.cards[i];
	const lang = gv.g.files[gv.g.nodes[i].file].lang;
	for (let j = 0z; j < len(c.lines); j += 1) {
		const line = c.lines[j];
		syntax::highlight_line(lang, syntax::NORMAL, line, &gv.pv.tmp);
		const sp = gv.pv.tmp;
		let si = 0z;
		let p = 0z;
		let x = 0.0f32;
		for (p < len(line)) {
			if (line[p] == 32) {
				x += gv.sp;
				p += 1;
				continue;
			};
			for (si < len(sp) && sp[si].end <= p) {
				si += 1;
			};
			let kind = 0u8;
			let stop = len(line);
			if (si < len(sp)) {
				if (sp[si].start <= p) {
					kind = sp[si].kind: u8;
					stop = sp[si].end;
				} else {
					stop = sp[si].start;
				};
			};
			if (stop > len(line)) {
				stop = len(line);
			};
			const from = p;
			const x0 = x;
			for (p < stop && line[p] != 32) {
				const (pi, k, n) = glyph_at(line, p);
				if (n == 0 || pi == NPAGE) {
					p += 1;
					continue;
				};
				x += gv.pages[pi].adv[k];
				p += n;
			};
			append(c.runs, run {
				line = j: u8, kind = kind, from = from: u16, to = p: u16, x0 = x0, x1 = x,
			})!;
		};
	};
	c.lexed = true;
};

// Makes sure the runs of a card are there. false: this frame has spent its time, the card
// has to wait for the next one.
fn card_runs(gv: *gview, i: size) bool = {
	if (gv.cards[i].lexed) {
		return true;
	};
	if (gv.row_ns > ROW_BUDGET_NS) {
		gv.row_wait = true;
		return false;
	};
	const t0 = sdl_get_ticks_ns();
	lex_card(gv, i);
	gv.row_ns += sdl_get_ticks_ns() - t0;
	return true;
};

// ---- edges ----

fn gquad(gv: *gview, x0: f32, y0: f32, x1: f32, y1: f32, hw: f32, col: theme::rgb, a: f32) void = {
	let dx = x1 - x0;
	let dy = y1 - y0;
	const l = math::sqrtf64((dx * dx + dy * dy + 0.0001f32): f64): f32;
	dx /= l;
	dy /= l;
	const nx = -dy * hw;
	const ny = dx * hw;
	const base = len(gv.ev): int;
	const r = (col.r: f32) / 255.0f32;
	const g = (col.g: f32) / 255.0f32;
	const b = (col.b: f32) / 255.0f32;
	append(gv.ev, vertex { x = x0 + nx, y = y0 + ny, r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	append(gv.ev, vertex { x = x0 - nx, y = y0 - ny, r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	append(gv.ev, vertex { x = x1 + nx, y = y1 + ny, r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	append(gv.ev, vertex { x = x1 - nx, y = y1 - ny, r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	append(gv.eidx, [base, base + 1, base + 2, base + 1, base + 3, base + 2]...)!;
};

fn gtri(gv: *gview, ax: f32, ay: f32, bx: f32, by: f32, cx: f32, cy: f32, col: theme::rgb, a: f32) void = {
	const base = len(gv.ev): int;
	const r = (col.r: f32) / 255.0f32;
	const g = (col.g: f32) / 255.0f32;
	const b = (col.b: f32) / 255.0f32;
	append(gv.ev, vertex { x = ax, y = ay, r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	append(gv.ev, vertex { x = bx, y = by, r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	append(gv.ev, vertex { x = cx, y = cy, r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	append(gv.eidx, [base, base + 1, base + 2]...)!;
};

// Point where the ray from the center of a box towards (tx, ty) leaves the box.
fn border_point(cx: f32, cy: f32, hw: f32, hh: f32, tx: f32, ty: f32) (f32, f32) = {
	const dx = tx - cx;
	const dy = ty - cy;
	const adx = if (dx < 0.0f32) -dx else dx;
	const ady = if (dy < 0.0f32) -dy else dy;
	if (adx < 0.001f32 && ady < 0.001f32) {
		return (cx, cy);
	};
	let t = 1.0e9f32;
	if (adx > 0.001f32) {
		t = hw / adx;
	};
	if (ady > 0.001f32 && hh / ady < t) {
		t = hh / ady;
	};
	return (cx + dx * t, cy + dy * t);
};

// An arrow from box a to box b (screen centers and half sizes), a gentle curve with a head.
fn arrow_between(
	gv: *gview, ax: f32, ay: f32, ahw: f32, ahh: f32, bx: f32, by: f32, bhw: f32, bhh: f32,
	hw: f32, head: f32, col: theme::rgb, alpha: f32,
) void = {
	const (p0x, p0y) = border_point(ax, ay, ahw, ahh, bx, by);
	const (p1x, p1y) = border_point(bx, by, bhw, bhh, ax, ay);
	const dx = p1x - p0x;
	const dy = p1y - p0y;
	const dist = math::sqrtf64((dx * dx + dy * dy + 0.01f32): f64): f32;
	if (dist < 2.0f32) {
		return;
	};
	const bend = 0.12f32 * dist;
	const mx = (p0x + p1x) / 2.0f32 - dy / dist * bend;
	const my = (p0y + p1y) / 2.0f32 + dx / dist * bend;
	let segs = (dist / 40.0f32): size + 5;
	if (segs > 28) {
		segs = 28;
	};
	const tx = p1x - mx;
	const ty = p1y - my;
	const tl = math::sqrtf64((tx * tx + ty * ty + 0.0001f32): f64): f32;
	let lx = p0x;
	let ly = p0y;
	for (let k = 1z; k <= segs; k += 1) {
		const t = (k: f32) / (segs: f32);
		const u1 = 1.0f32 - t;
		let qx = u1 * u1 * p0x + 2.0f32 * u1 * t * mx + t * t * p1x;
		let qy = u1 * u1 * p0y + 2.0f32 * u1 * t * my + t * t * p1y;
		if (k == segs) {
			qx = p1x - tx / tl * head * 0.8f32;
			qy = p1y - ty / tl * head * 0.8f32;
		};
		gquad(gv, lx, ly, qx, qy, hw, col, alpha);
		lx = qx;
		ly = qy;
	};
	const ux = tx / tl;
	const uy = ty / tl;
	const hx = p1x - ux * head;
	const hy = p1y - uy * head;
	gtri(gv, p1x, p1y, hx - uy * head * 0.45f32, hy + ux * head * 0.45f32, hx + uy * head * 0.45f32, hy - ux * head * 0.45f32, col, alpha);
};

fn flush_edges(gv: *gview, ren: *opaque) void = {
	if (len(gv.ev) > 0) {
		sdl_render_geometry(ren, null, &gv.ev[0], len(gv.ev): int, &gv.eidx[0], len(gv.eidx): int);
	};
	delete(gv.ev[..]);
	delete(gv.eidx[..]);
};

fn on_screen(gv: *gview, x0: f32, y0: f32, x1: f32, y1: f32) bool = {
	const minx = if (x0 < x1) x0 else x1;
	const maxx = if (x0 < x1) x1 else x0;
	const miny = if (y0 < y1) y0 else y1;
	const maxy = if (y0 < y1) y1 else y0;
	return !(maxx < gv.ax || minx > gv.ax + gv.aw || maxy < gv.ay || miny > gv.ay + gv.ah);
};

// Links between single cards: all of them (detail) or only the ones of the focused card.
// Bulb color of the e-th link: amber, cranberry, pine and cream take turns.
fn garland_color(th: *theme::theme, e: size) theme::rgb = {
	switch (e % 4) {
	case 0 =>
		return th.accent;
	case 1 =>
		return th.syn[1];
	case 2 =>
		return th.syn[4];
	case =>
		return th.syn[3];
	};
};

fn card_edge(gv: *gview, th: *theme::theme, e: size, has_hot: bool, is_hot: bool) void = {
	const s = gv.scale;
	const z = gv.zoom;
	const ed = gv.g.edges[e];
	const na = &gv.g.nodes[ed.from];
	const nb = &gv.g.nodes[ed.to];
	if (na.hidden || nb.hidden) {
		return;
	};
	const ax = to_sx(gv, na.x);
	const ay = to_sy(gv, na.y);
	const bx = to_sx(gv, nb.x);
	const by = to_sy(gv, nb.y);
	if (!on_screen(gv, ax, ay, bx, by)) {
		return;
	};
	// Without a focused card only links between cards that are both on the screen are drawn;
	// links that run off to far away files would only cover the picture with lines.
	if (!is_hot && !(in_area(gv, ax, ay) && in_area(gv, bx, by))) {
		return;
	};
	let alpha = 0.32f32;
	if (has_hot) {
		alpha = if (is_hot) 0.95f32 else 0.06f32;
	};
	let col = if (is_hot) th.accent else node_color(gv, th, ed.to);
	if (th.hearth) {
		col = if (is_hot) th.accent else garland_color(th, e);
		if (!has_hot) {
			alpha = 0.6f32;
		};
	};
	let hw = (if (is_hot) 1.7f32 else 1.0f32) * s * (if (z < 0.5f32) 0.5f32 + z else 1.0f32);
	if (hw < 0.6f32) {
		hw = 0.6f32;
	};
	const head = 12.0f32 * s * (if (z < 0.6f32) 0.6f32 + z * 0.5f32 else 1.0f32);
	if (th.hearth) {
		// soft halo under the line, like a lit string of bulbs
		arrow_between(gv, ax, ay, na.w * z / 2.0f32 + 3.0f32 * z, na.h * z / 2.0f32 + 3.0f32 * z,
			bx, by, nb.w * z / 2.0f32 + 5.0f32 * z, nb.h * z / 2.0f32 + 5.0f32 * z, hw * 3.4f32, head, col, alpha * 0.16f32);
	};
	arrow_between(gv, ax, ay, na.w * z / 2.0f32 + 3.0f32 * z, na.h * z / 2.0f32 + 3.0f32 * z,
		bx, by, nb.w * z / 2.0f32 + 5.0f32 * z, nb.h * z / 2.0f32 + 5.0f32 * z, hw, head, col, alpha);
};

fn draw_card_edges(gv: *gview, th: *theme::theme, ren: *opaque, detail: bool, has_hot: bool, hot: size) void = {
	if (detail) {
		// both ends of such a link are on the screen, so the cards on the screen lead to all of them
		for (let k = 0z; k < len(gv.vis); k += 1) {
			const i = gv.vis[k];
			const ls = graph::links_of(&gv.g, i);
			for (let l = 0z; l < len(ls); l += 1) {
				const ed = gv.g.edges[ls[l]];
				if (ed.from != i || (has_hot && (ed.from == hot || ed.to == hot))) {
					continue;
				};
				card_edge(gv, th, ls[l], has_hot, false);
			};
		};
	};
	// the links of the focused card go on top
	if (has_hot) {
		const ls = graph::links_of(&gv.g, hot);
		for (let l = 0z; l < len(ls); l += 1) {
			card_edge(gv, th, ls[l], true, true);
		};
	};
	flush_edges(gv, ren);
};

// Arrows between whole files; the thicker, the more links.
fn draw_file_edges(gv: *gview, th: *theme::theme, ren: *opaque, has_hot: bool, hot_file: size) void = {
	// counted per pair of files by the graph, whenever the links or the view change
	const fl = gv.g.flinks;
	if (len(fl) == 0 || len(gv.frames) != len(gv.g.files)) {
		return;
	};
	const s = gv.scale;
	const z = gv.zoom;
	let pairs = len(fl);
	// Keep the strongest links only (about 36 arrows at most).
	let min_w = 1.0f32;
	for (let tries = 0z; tries < 14 && pairs > 14 && !has_hot; tries += 1) {
		min_w = if (min_w < 3.0f32) min_w + 1.0f32 else min_w * 1.5f32;
		pairs = 0;
		for (let i = 0z; i < len(fl); i += 1) {
			if (fl[i].w >= min_w) {
				pairs += 1;
			};
		};
	};
	for (let k = 0z; k < len(fl); k += 1) {
		const i = fl[k].from;
		const j = fl[k].to;
		const w = fl[k].w;
		if (!gv.frames[i].shown || !gv.frames[j].shown) {
			continue;
		};
		const fa = &gv.frames[i];
		const fb = &gv.frames[j];
		const ax = to_sx(gv, (fa.x0 + fa.x1) / 2.0f32);
		const ay = to_sy(gv, (fa.y0 + fa.y1) / 2.0f32);
		const bx = to_sx(gv, (fb.x0 + fb.x1) / 2.0f32);
		const by = to_sy(gv, (fb.y0 + fb.y1) / 2.0f32);
		if (!on_screen(gv, ax, ay, bx, by)) {
			continue;
		};
		// Without a focused file only the strongest links are drawn, so the overview stays readable;
		// with one, all its links (and nothing else).
		if (has_hot && i != hot_file && j != hot_file) {
			continue;
		};
		if (!has_hot && w < min_w) {
			continue;
		};
		let hw = (0.9f32 + 0.22f32 * math::sqrtf64(w: f64): f32) * s;
		if (hw > 3.2f32 * s) {
			hw = 3.2f32 * s;
		};
		if (z < 0.3f32) {
			hw *= 1.5f32;
		};
		arrow_between(gv, ax, ay, (fa.x1 - fa.x0) * z / 2.0f32, (fa.y1 - fa.y0) * z / 2.0f32,
			bx, by, (fb.x1 - fb.x0) * z / 2.0f32 + 4.0f32 * s, (fb.y1 - fb.y0) * z / 2.0f32 + 4.0f32 * s,
			hw, (9.0f32 + 2.0f32 * hw / s) * s, th.accent, if (has_hot) 0.85f32 else 0.40f32);
	};
	flush_edges(gv, ren);
};

// ---- frames ----

fn base_name(p: str) str = paths::basename(p);

fn hash_str(s: str) u32 = {
	let h = 2166136261u32;
	const b = strings::toutf8(s);
	for (let i = 0z; i < len(b); i += 1) {
		h = (h ^ (b[i]: u32)) * 16777619u32;
	};
	return h;
};

// A pleasant color for a file: hue from the path, fixed saturation and brightness.
fn hsv_color(hue: f32, sat: f32, val: f32) theme::rgb = {
	const h = hue / 60.0f32;
	const i = math::floorf64(h: f64): f32;
	const f = h - i;
	const p = val * (1.0f32 - sat);
	const q = val * (1.0f32 - sat * f);
	const t = val * (1.0f32 - sat * (1.0f32 - f));
	let r = val;
	let g = t;
	let b = p;
	switch ((i: int) % 6) {
	case 1 =>
		r = q; g = val; b = p;
	case 2 =>
		r = p; g = val; b = t;
	case 3 =>
		r = p; g = q; b = val;
	case 4 =>
		r = t; g = p; b = val;
	case 5 =>
		r = val; g = p; b = q;
	case => void;
	};
	return theme::rgb { r = (r * 255.0f32): u8, g = (g * 255.0f32): u8, b = (b * 255.0f32): u8 };
};

fn file_color(gv: *gview, fi: size) theme::rgb = {
	if (len(gv.fcolors) != len(gv.g.files)) {
		free(gv.fcolors);
		gv.fcolors = [];
		for (let i = 0z; i < len(gv.g.files); i += 1) {
			const hue = ((hash_str(gv.g.files[i].path) % 360u32): f32);
			append(gv.fcolors, hsv_color(hue, 0.55f32, 0.92f32))!;
		};
	};
	return gv.fcolors[fi];
};

fn node_color(gv: *gview, th: *theme::theme, i: size) theme::rgb = {
	const n = &gv.g.nodes[i];
	if (gv.color_file) {
		return file_color(gv, n.file);
	};
	return kind_color(th, if (n.kind == graph::nkind::TYPE) (syntax::kind::TYPE: u8) else (syntax::kind::FUNCTION: u8));
};

fn tail_from(s: str, at: size) str = strings::fromutf8_unsafe(strings::toutf8(s)[at..]);

// The path p relative to the project folder, or void when p is not inside it.
fn relative(gv: *gview, p: str) (str | void) = {
	if (len(gv.root) > 0 && strings::hasprefix(p, gv.root)) {
		const rest = tail_from(p, len(gv.root));
		if (strings::hasprefix(rest, "/")) {
			return tail_from(rest, 1);
		};
	};
	return void;
};

// Name of a folder relative to the project folder.
fn folder_title(gv: *gview, dir: str) str = {
	if (dir == gv.root || len(dir) == 0) {
		return "(project root)";
	};
	match (relative(gv, dir)) {
	case let r: str =>
		return r;
	case void =>
		return dir;
	};
};

// Name shown on a frame: the path relative to the project folder.
fn frame_title(gv: *gview, path: str) str = {
	match (relative(gv, path)) {
	case let r: str =>
		return r;
	case void =>
		return base_name(path);
	};
};

// World boxes of all file frames (from their shown cards), one pass over the nodes.
fn compute_frames(gv: *gview) void = {
	const nf = len(gv.g.files);
	if (len(gv.frames) != nf) {
		free(gv.frames);
		gv.frames = [];
	};
	if (len(gv.frames) != nf) {
		gv.frames = alloc([frame {
			shown = false, x0 = 0.0f32, y0 = 0.0f32, x1 = 0.0f32, y1 = 0.0f32,
			hx0 = 0.0f32, hy0 = 0.0f32, hx1 = 0.0f32, hy1 = 0.0f32, count = 0,
		}...], nf)!;
	};
	for (let i = 0z; i < nf; i += 1) {
		gv.frames[i].shown = false;
		gv.frames[i].count = 0;
	};
	for (let i = 0z; i < len(gv.g.nodes); i += 1) {
		const n = &gv.g.nodes[i];
		if (n.hidden) {
			continue;
		};
		const f = &gv.frames[n.file];
		const x0 = n.x - n.w / 2.0f32;
		const y0 = n.y - n.h / 2.0f32;
		const x1 = n.x + n.w / 2.0f32;
		const y1 = n.y + n.h / 2.0f32;
		if (!f.shown) {
			f.shown = true;
			f.x0 = x0;
			f.y0 = y0;
			f.x1 = x1;
			f.y1 = y1;
		} else {
			f.x0 = if (x0 < f.x0) x0 else f.x0;
			f.y0 = if (y0 < f.y0) y0 else f.y0;
			f.x1 = if (x1 > f.x1) x1 else f.x1;
			f.y1 = if (y1 > f.y1) y1 else f.y1;
		};
		f.count += 1;
	};
	const ng = len(gv.g.group_names);
	if (len(gv.groups) != ng) {
		free(gv.groups);
		gv.groups = [];
	};
	if (len(gv.groups) != ng) {
		gv.groups = alloc([gbox { shown = false, x0 = 0.0f32, y0 = 0.0f32, x1 = 0.0f32, y1 = 0.0f32 }...], ng)!;
	};
	for (let k = 0z; k < ng; k += 1) {
		gv.groups[k].shown = false;
	};
	const s = gv.scale;
	for (let i = 0z; i < nf; i += 1) {
		const f = &gv.frames[i];
		if (f.shown) {
			f.x0 -= graph::FRAME_PAD;
			f.x1 += graph::FRAME_PAD;
			f.y0 -= graph::FRAME_TOP;
			f.y1 += graph::FRAME_PAD;
			const k = gv.g.files[i].group;
			if (gv.g.by_folders && k < ng) {
				const b = &gv.groups[k];
				if (!b.shown) {
					b.shown = true;
					b.x0 = f.x0;
					b.y0 = f.y0;
					b.x1 = f.x1;
					b.y1 = f.y1;
				} else {
					b.x0 = if (f.x0 < b.x0) f.x0 else b.x0;
					b.y0 = if (f.y0 < b.y0) f.y0 else b.y0;
					b.x1 = if (f.x1 > b.x1) f.x1 else b.x1;
					b.y1 = if (f.y1 > b.y1) f.y1 else b.y1;
				};
			};
		};
	};
	if (s < 0.0f32) {
		return;
	};
};

// Folder containers with the folder name: the structure of the project.
fn draw_group_boxes(a: *app, full: *canvas, th: *theme::theme) void = {
	const gv = &a.gv;
	const u = &a.u;
	const s = gv.scale;
	const z = gv.zoom;
	if (!gv.g.by_folders) {
		return;
	};
	for (let k = 0z; k < len(gv.groups); k += 1) {
		const b = &gv.groups[k];
		if (!b.shown) {
			continue;
		};
		const pad = 56.0f32;
		const top = group_top(gv);
		const x = to_sx(gv, b.x0 - pad);
		const y = to_sy(gv, b.y0 - top);
		const w = (b.x1 - b.x0 + 2.0f32 * pad) * z;
		const h = (b.y1 - b.y0 + top + pad) * z;
		if (x > gv.ax + gv.aw || y > gv.ay + gv.ah || x + w < gv.ax || y + h < gv.ay) {
			continue;
		};
		rrect(u, full.ren, x, y, w, h, 26.0f32 * s * z, th.fg, 0.05f32);
		rrect(u, full.ren, x + 1.5f32 * s, y + 1.5f32 * s, w - 3.0f32 * s, h - 3.0f32 * s, 26.0f32 * s * z, panel_color(th, 0.03f32), 0.55f32);
	};
};

fn group_labz(z: f32) f32 = if (z > 1.0f32) z * 1.2f32 else 1.5f32;

// Top band of a folder container (world units): tall enough for its name at any zoom.
fn group_top(gv: *gview) f32 = {
	const labz = group_labz(gv.zoom);
	let t = (gv.g_lh * labz + 26.0f32 * gv.scale) / gv.zoom;
	if (t < 170.0f32) {
		t = 170.0f32;
	};
	if (t > 300.0f32) {
		t = 300.0f32;
	};
	return t;
};

// Folder names, drawn over the frames.
fn draw_group_labels(a: *app, full: *canvas, th: *theme::theme) void = {
	const gv = &a.gv;
	const u = &a.u;
	const s = gv.scale;
	const z = gv.zoom;
	if (!gv.g.by_folders) {
		return;
	};
	const labz = group_labz(z);
	const top = group_top(gv);
	for (let k = 0z; k < len(gv.groups); k += 1) {
		const b = &gv.groups[k];
		if (!b.shown) {
			continue;
		};
		const x = to_sx(gv, b.x0 - 56.0f32);
		const y = to_sy(gv, b.y0 - top);
		const w = (b.x1 - b.x0 + 112.0f32) * z;
		if (x > gv.ax + gv.aw || y > gv.ay + gv.ah || x + w < gv.ax || y + top * z < gv.ay) {
			continue;
		};
		const name = folder_title(gv, gv.g.group_names[k]);
		const row = match (grow(gv, full.ren, 9000000 + k * 4, strings::toutf8(name), plain_lang())) {
		case let r: *row_cache =>
			yield r;
		case null =>
			continue;
		};
		let sc = labz;
		const maxw = w - 40.0f32 * s;
		if (maxw < 30.0f32 * s) {
			continue;
		};
		if (row.w * sc > maxw) {
			sc = maxw / row.w;
		};
		const ly = y - gv.g_lh * sc - 2.0f32 * s;
		rrect(u, full.ren, x + 12.0f32 * s, ly - 2.0f32 * s, row.w * sc + 20.0f32 * s, gv.g_lh * sc + 6.0f32 * s, 8.0f32 * s, panel_color(th, 0.10f32), 0.8f32);
		draw_row_z(gv, full.ren, th, row, x + 22.0f32 * s, ly, sc, maxw, 0.95f32, &th.accent);
	};
};

// Frames of files.
fn draw_frame_boxes(a: *app, full: *canvas, th: *theme::theme) void = {
	const gv = &a.gv;
	const u = &a.u;
	const s = gv.scale;
	const z = gv.zoom;
	for (let i = 0z; i < len(gv.frames); i += 1) {
		const f = &gv.frames[i];
		if (!f.shown) {
			continue;
		};
		const x = to_sx(gv, f.x0);
		const y = to_sy(gv, f.y0);
		const w = (f.x1 - f.x0) * z;
		const h = (f.y1 - f.y0) * z;
		if (x > gv.ax + gv.aw || y > gv.ay + gv.ah || x + w < gv.ax || y + h < gv.ay) {
			continue;
		};
		const r = 18.0f32 * s * z;
		const tint = file_color(gv, i);
		const sel = gv.has_fsel && gv.fsel == i;
		brrect(&gv.sb, u.retro, x, y, w, h, r, if (sel) th.accent else tint, if (sel) 0.9f32 else if (gv.color_file) 0.55f32 else 0.16f32);
		brrect(&gv.sb, u.retro, x + 1.5f32 * s, y + 1.5f32 * s, w - 3.0f32 * s, h - 3.0f32 * s, r, panel_color(th, 0.045f32), 0.94f32);
	};
	bflush(&gv.sb, full.ren, null);
};

// File names, drawn over the cards.
fn draw_frame_labels(a: *app, full: *canvas, th: *theme::theme) void = {
	const gv = &a.gv;
	const u = &a.u;
	const s = gv.scale;
	const z = gv.zoom;
	const labz = if (z > 0.9f32) z else 0.9f32;
	for (let i = 0z; i < len(gv.frames); i += 1) {
		const f = &gv.frames[i];
		if (!f.shown) {
			continue;
		};
		const x = to_sx(gv, f.x0);
		const y = to_sy(gv, f.y0);
		const w = (f.x1 - f.x0) * z;
		const h = (f.y1 - f.y0) * z;
		f.hx0 = x;
		f.hy0 = y;
		f.hx1 = x + w;
		f.hy1 = y + (if (graph::FRAME_TOP * z > gv.g_lh * labz + 10.0f32 * s) graph::FRAME_TOP * z else gv.g_lh * labz + 10.0f32 * s);
		if (x > gv.ax + gv.aw || y > gv.ay + gv.ah || x + w < gv.ax || y + h < gv.ay) {
			continue;
		};
		const maxw = w - 20.0f32 * s;
		if (maxw < 24.0f32 * s) {
			continue;
		};
		const title = strings::toutf8(frame_title(gv, gv.g.files[i].path));
		const key = 8000000 + i * 4;
		let lw = gmeasure(gv, full.ren, key, title) * labz;
		if (lw <= 0.0f32) {
			continue;
		};
		let sc = labz;
		if (lw > maxw) {
			sc = labz * maxw / lw;
			lw = maxw;
		};
		const ly = y + 6.0f32 * s * labz;
		const hot = (gv.drag == drag_kind::FILE && gv.drag_file == i) || (gv.has_fsel && gv.fsel == i);
		brrect(&gv.sb, u.retro, x + 8.0f32 * s, ly - 3.0f32 * s, lw + 16.0f32 * s, gv.g_lh * sc + 8.0f32 * s, 8.0f32 * s, panel_color(th, 0.12f32), if (hot) 0.98f32 else 0.86f32);
		gtext(gv, full.ren, th, key, title, x + 16.0f32 * s, ly + s, sc, lw + 2.0f32, if (hot) th.accent else th.fg, 0.96f32);
	};
	bflush(&gv.sb, full.ren, null);
	flush_text(gv, full.ren);
};

// ---- cards ----

// Colors of a card in this frame.
type cstyle = struct {
	kcol: theme::rgb,
	// Opacity of everything that is not the focus.
	k: f32,
	frozen: bool,
	lit: bool,
};

fn card_style(gv: *gview, th: *theme::theme, i: size, dim: bool) cstyle = {
	let kcol = node_color(gv, th, i);
	const frozen = th.hearth && dim;
	// Hearth: cards next to the focus glow amber, the rest frost over
	const lit = th.hearth && !dim && (gv.has_sel || gv.has_hover) && gv.near[i];
	if (frozen) {
		kcol = theme::frost(kcol, 60);
	} else if (lit) {
		kcol = th.accent;
	};
	return cstyle { kcol = kcol, k = if (dim) 0.4f32 else 1.0f32, frozen = frozen, lit = lit };
};

// The box of a card, and its code when that is drawn as bars; all of it goes into gv.sb.
fn card_box(a: *app, th: *theme::theme, i: size, dim: bool, lod: code_lod) void = {
	const gv = &a.gv;
	const b = &gv.sb;
	const retro = a.u.retro;
	const s = gv.scale;
	const z = gv.zoom;
	const n = &gv.g.nodes[i];
	const x = to_sx(gv, n.x - n.w / 2.0f32);
	const y = to_sy(gv, n.y - n.h / 2.0f32);
	const w = n.w * z;
	const h = n.h * z;
	const selected = gv.has_sel && gv.sel == i;
	const hovered = gv.has_hover && gv.hover == i;
	const editing = gv.editing && gv.edit_node == i;
	const st = card_style(gv, th, i, dim);
	const k = st.k;
	const r = 10.0f32 * s * z;

	let edge_a = 0.22f32;
	if (hovered) {
		edge_a = 0.6f32;
	};
	if (selected) {
		edge_a = 1.0f32;
	};
	if (st.lit && !selected) {
		edge_a = 0.75f32;
	};
	const ecol = if (selected) th.accent else st.kcol;
	const bw = 1.5f32 * s * z;
	brrect(b, retro, x - bw, y - bw, w + 2.0f32 * bw, h + 2.0f32 * bw, r + 1.5f32, ecol, edge_a * k);
	brrect(b, retro, x, y, w, h, r, if (st.frozen) theme::frost(panel_color(th, 0.075f32), 22) else panel_color(th, 0.075f32), 0.985f32);

	const hh = (gv.g_lh + 12.0f32 * s) * z;
	brrect(b, retro, x, y, w, hh, r, st.kcol, 0.16f32 * k);
	// a mark for functions that were tried and rolled back; readable even zoomed out
	if (n.kind == graph::nkind::FN && grave_count(a, gv.g.files[n.file].path, n.name) > 0) {
		brrect(b, retro, x - 4.0f32 * s * z, y - 4.0f32 * s * z, 12.0f32 * s * z, 12.0f32 * s * z,
			6.0f32 * s * z, th.accent, 1.0f32);
	};
	if (n.pinned && z >= TEXT_ZOOM) {
		brrect(b, retro, x + w - 9.0f32 * s * z, y + 5.0f32 * s * z, 5.0f32 * s * z, 5.0f32 * s * z, 2.5f32 * s * z, th.accent, 0.9f32 * k);
	};
	if (lod == code_lod::BOX || (editing && gv.ex > 0.5f32)) {
		return;
	};

	const c = &gv.cards[i];
	const pad = 12.0f32 * s * z;
	const inner = w - 2.0f32 * pad;
	const lh = gv.g_lh * z;
	const ly = y + hh + 6.0f32 * s * z;
	const bar_h = lh * 0.5f32;
	const runs = c.fast && lod != code_lod::LINES && card_runs(gv, i);
	if (lod == code_lod::TEXT) {
		if (runs || !c.fast) {
			// card_text draws the code
			return;
		};
	};
	if (runs) {
		for (let j = 0z; j < len(c.runs); j += 1) {
			const rn = &c.runs[j];
			const x0 = rn.x0 * z;
			let x1 = rn.x1 * z;
			if (x1 > inner) {
				x1 = inner;
			};
			brect(b, x + pad + x0, ly + ((rn.line: f32) + 0.28f32) * lh, x1 - x0, bar_h, kind_color(th, rn.kind), 0.8f32 * k);
		};
	} else {
		const col = mix(th.fg, th.bg, 0.45f32);
		for (let j = 0z; j < len(c.lines); j += 1) {
			const x0 = c.lx0[j] * z;
			let x1 = c.lx1[j] * z;
			if (x1 > inner) {
				x1 = inner;
			};
			brect(b, x + pad + x0, ly + ((j: f32) + 0.28f32) * lh, x1 - x0, bar_h, col, 0.55f32 * k);
		};
	};
	if (c.more > 0) {
		let mw = 40.0f32 * s * z;
		if (mw > inner) {
			mw = inner;
		};
		brect(b, x + pad, ly + ((len(c.lines): f32) + 0.28f32) * lh, mw, bar_h, mix(th.fg, th.bg, 0.6f32), 0.5f32 * k);
	};
};

// The text of a card: the header, and the code when it is big enough to read.
fn card_text(a: *app, full: *canvas, th: *theme::theme, i: size, dim: bool, lod: code_lod) void = {
	const gv = &a.gv;
	const ren = full.ren;
	const s = gv.scale;
	const z = gv.zoom;
	// Names only when the card is big enough to read.
	if (z < 0.26f32) {
		return;
	};
	const n = &gv.g.nodes[i];
	const x = to_sx(gv, n.x - n.w / 2.0f32);
	const y = to_sy(gv, n.y - n.h / 2.0f32);
	const w = n.w * z;
	const editing = gv.editing && gv.edit_node == i;
	const st = card_style(gv, th, i, dim);
	const k = st.k;
	const hh = (gv.g_lh + 12.0f32 * s) * z;
	const pad = 12.0f32 * s * z;
	const ty = y + (hh - gv.g_lh * z) / 2.0f32;
	const inner = w - 2.0f32 * pad;
	const is_type = n.kind == graph::nkind::TYPE;
	const kind_txt = if (is_type) "type" else "fn";
	const kw = gtext(gv, ren, th, if (is_type) KIND_KEY + 1 else KIND_KEY, strings::toutf8(kind_txt),
		x + pad, ty, z, inner, st.kcol, 0.95f32 * k) + 8.0f32 * s * z;
	const namecol = if (st.frozen) theme::frost(th.fg, 35) else th.fg;
	const nw = gtext(gv, ren, th, i * 16 + 1, strings::toutf8(n.name), x + pad + kw, ty, z, inner - kw, namecol, k);
	if (z < TEXT_ZOOM) {
		return;
	};
	let used = kw + nw;
	if (!is_type && grave_count(a, gv.g.files[n.file].path, n.name) > 0) {
		used += 10.0f32 * s * z;
		used += gtext(gv, ren, th, KIND_KEY + 2, strings::toutf8("tried"), x + pad + used, ty, z,
			inner - used, th.accent, k);
	};
	// File and line, right aligned if there is room.
	const c = &gv.cards[i];
	const label = strings::toutf8(c.label);
	const lw = gmeasure(gv, ren, i * 16 + 2, label) * z;
	const fx = x + w - pad - lw;
	if (lw > 0.0f32 && fx > x + pad + used + 14.0f32 * s * z) {
		gtext(gv, ren, th, i * 16 + 2, label, fx, ty, z, lw + 1.0f32, mix(th.fg, th.bg, 0.55f32), k);
	};
	if (lod != code_lod::TEXT || (editing && gv.ex > 0.5f32)) {
		return;
	};
	// Code preview.
	const lh = gv.g_lh * z;
	const ly = y + hh + 6.0f32 * s * z;
	if (c.fast) {
		if (!c.lexed) {
			// still bars, see card_box
			return;
		};
		for (let j = 0z; j < len(c.runs); j += 1) {
			const rn = &c.runs[j];
			const line = c.lines[rn.line: size];
			put_glyphs(gv, line[(rn.from: size)..(rn.to: size)], x + pad + rn.x0 * z, ly + (rn.line: f32) * lh,
				z, x + pad + inner, kind_color(th, rn.kind), 0.92f32 * k);
		};
	} else {
		const lang = gv.g.files[n.file].lang;
		for (let j = 0z; j < len(c.lines); j += 1) {
			if (len(c.lines[j]) == 0) {
				continue;
			};
			match (grow(gv, ren, i * 16 + 3 + j, c.lines[j], lang)) {
			case let row: *row_cache =>
				draw_row_z(gv, ren, th, row, x + pad, ly + (j: f32) * lh, z, inner, 0.92f32 * k, null);
			case null => void;
			};
		};
	};
	if (c.more > 0) {
		gtext(gv, ren, th, i * 16 + 3 + NLINES, strings::toutf8(c.more_msg), x + pad, ly + (len(c.lines): f32) * lh,
			z, inner, mix(th.fg, th.bg, 0.5f32), k);
	};
};

// A single card on top of the others.
fn draw_card(a: *app, full: *canvas, th: *theme::theme, i: size, dim: bool, lod: code_lod) void = {
	card_box(a, th, i, dim, lod);
	bflush(&a.gv.sb, full.ren, null);
	card_text(a, full, th, i, dim, lod);
	flush_text(&a.gv, full.ren);
};

// Grows the edited card to editor size and back.
fn update_edit_size(a: *app, dt: f32) void = {
	const gv = &a.gv;
	if (!gv.editing) {
		gv.ex = anim::approach(gv.ex, 0.0f32, 14.0f32, dt, 0.005f32);
		return;
	};
	const before = gv.ex;
	gv.ex = anim::approach(gv.ex, 1.0f32, 12.0f32, dt, 0.005f32);
	const n = &gv.g.nodes[gv.edit_node];
	const c = &gv.cards[gv.edit_node];
	let bw = gv.aw * 0.62f32;
	if (bw < 520.0f32 * gv.scale) {
		bw = 520.0f32 * gv.scale;
	};
	if (bw > 980.0f32 * gv.scale) {
		bw = 980.0f32 * gv.scale;
	};
	const hh = gv.g_lh + 12.0f32 * gv.scale;
	const elh = ttf_get_font_line_skip(a.efont): f32;
	let lines = buffer::line_count(&gv.ed.buf);
	if (lines < 6) {
		lines = 6;
	};
	let bh = hh + 14.0f32 * gv.scale + (lines: f32) * elh + 16.0f32 * gv.scale;
	const maxh = gv.ah - 60.0f32 * gv.scale;
	if (bh > maxh) {
		bh = maxh;
	};
	if (bh < c.h) {
		bh = c.h;
	};
	const e = anim::ease_out(gv.ex);
	n.w = c.w + (bw - c.w) * e;
	n.h = c.h + (bh - c.h) * e;
	if (gv.ex != before) {
		graph::reheat(&gv.g);
	};
	// The camera follows the edited card at 1:1.
	gv.tzoom = 1.0f32;
	gv.tcx = n.x;
	gv.tcy = n.y;
};

fn draw_overlay(a: *app, full: *canvas, th: *theme::theme) void = {
	const gv = &a.gv;
	const u = &a.u;
	const s = gv.scale;
	const ren = full.ren;
	const bh = 30.0f32 * s;
	const y = gv.ay + 12.0f32 * s;

	// Title chip, top left.
	const info = fmt::asprintf("{} nodes  {} links", graph::shown(&gv.g), gv.g.links)!;
	defer free(info);
	const iw = text_w(u, full, info) + 28.0f32 * s;
	rrect(u, ren, gv.ax + 12.0f32 * s, y, iw, bh, 9.0f32 * s, panel_color(th, 0.10f32), 0.92f32);
	draw_text(u, full, info, gv.ax + 26.0f32 * s, y + (bh - full.lh) / 2.0f32, th.fg, 0.95f32);

	// Buttons, top right. If there is no room next to the chip, the least important ones go.
	let labels: [6]str = ["Refresh", "Re-layout", "Fit", "Focus", "Open in tab", "Edit"];
	if (gv.g.focused) {
		labels[3] = "Show all";
	};
	let acts: [6]action = [action::GRAPH_REFRESH, action::GRAPH_RELAYOUT, action::GRAPH_FIT, action::GRAPH_FOCUS, action::GRAPH_OPEN, action::GRAPH_EDIT];
	let shown: [6]bool = [true...];
	let need = 0.0f32;
	for (let i = 0z; i < 6; i += 1) {
		if (i >= 3 && !gv.has_sel && !(i == 3 && gv.g.focused)) {
			shown[i] = false;
			continue;
		};
		need += text_w(u, full, labels[i]) + 34.0f32 * s;
	};
	const room = gv.aw - iw - 36.0f32 * s;
	for (let i = 0z; i < 3 && need > room; i += 1) {
		if (shown[i]) {
			need -= text_w(u, full, labels[i]) + 34.0f32 * s;
			shown[i] = false;
		};
	};
	let x = gv.ax + gv.aw - 12.0f32 * s;
	for (let i = 0z; i < 6; i += 1) {
		if (!shown[i]) {
			continue;
		};
		const w = text_w(u, full, labels[i]) + 28.0f32 * s;
		x -= w;
		text_button(u, full, th, labels[i], acts[i], x, y, w, bh, 1.0f32);
		x -= 6.0f32 * s;
	};

	// Second row: filters and display options (the state is in the label).
	let y2 = y + bh + 8.0f32 * s;
	let x2 = gv.ax + 12.0f32 * s;
	let l2: [6]str = [
		if (gv.g.hide_tests) "Tests: hidden" else "Tests: shown",
		if (gv.g.kinds == 1) "Show: functions" else if (gv.g.kinds == 2) "Show: types" else "Show: all",
		if (gv.color_file) "Color: file" else "Color: kind",
		if (gv.g.by_folders) "Layout: folders" else "Layout: links",
		"",
		"",
	];
	let a2: [6]action = [action::GRAPH_TESTS, action::GRAPH_KINDS, action::GRAPH_COLOR, action::GRAPH_LAYOUT, action::GRAPH_DEPTH, action::GRAPH_DIR];
	let depth_txt = fmt::asprintf("Depth: {}", gv.g.depth)!;
	defer free(depth_txt);
	let n2 = 4z;
	if (gv.g.focused) {
		l2[4] = depth_txt;
		l2[5] = if (gv.g.dir == 1) "Links: uses" else if (gv.g.dir == 2) "Links: used by" else "Links: both";
		n2 = 6;
	};
	for (let i = 0z; i < n2; i += 1) {
		const w = text_w(u, full, l2[i]) + 28.0f32 * s;
		if (x2 + w > gv.ax + gv.aw - 12.0f32 * s) {
			break;
		};
		text_button(u, full, th, l2[i], a2[i], x2, y2, w, bh, 1.0f32);
		x2 += w + 6.0f32 * s;
	};

	if (len(gv.g.nodes) == 0) {
		const msg = "No functions or types found in this project";
		const w = text_w(u, full, msg);
		draw_text(u, full, msg, gv.ax + (gv.aw - w) / 2.0f32, gv.ay + gv.ah / 2.0f32, mix(th.fg, th.bg, 0.4f32), 1.0f32);
	};
	// Hint, bottom center.
	if (!gv.editing) {
		const hint = "drag: pan / move   wheel: zoom   double-click: edit   Space: neighbourhood   T tests  K kinds  C color  L layout   Esc: back";
		const w = text_w(u, full, hint);
		if (w < gv.aw - 40.0f32 * s) {
			draw_text(u, full, hint, gv.ax + (gv.aw - w) / 2.0f32, gv.ay + gv.ah - bh, mix(th.fg, th.bg, 0.55f32), 0.9f32);
		};
	};
};

// Draws the graph into the editor rectangle.
fn graph_frame(a: *app, full: *canvas, lay: layout, th: *theme::theme, now_ns: u64, idle_ms: u64, dt: f32) pace = {
	const gv = &a.gv;
	const ren = full.ren;
	const t0 = sdl_get_ticks_ns();
	gv.ax = lay.x;
	gv.ay = lay.y;
	gv.aw = lay.w;
	gv.ah = lay.h;
	gv.scale = a.scale;
	gv.g.aspect = 1.7f32 * lay.w / lay.h;
	const u = &a.u;
	const created0 = gv.created;
	gv.tick += 1;
	gv.row_ns = 0;
	gv.row_wait = false;
	atlas_measure(gv);
	for (let i = 0z; i < NPAGE; i += 1) {
		page_load(gv, ren, &gv.pages[i]);
	};

	// Simulation of the frames (cheap: only files move, cards keep their place) and camera.
	update_edit_size(a, dt);
	let moving = false;
	if (graph::moving(&gv.g)) {
		graph::step_timed(&gv.g, 2, 10);
		moving = true;
	};
	if (gv.autofit && !gv.editing) {
		fit_camera(gv);
	};
	if (gv.drag == drag_kind::NONE || gv.drag == drag_kind::TEXT) {
		const pz = gv.zoom;
		const px = gv.cx;
		const py = gv.cy;
		gv.zoom = anim::approach(gv.zoom, gv.tzoom, 10.0f32, dt, 0.002f32);
		gv.cx = anim::approach(gv.cx, gv.tcx, 10.0f32, dt, 0.5f32);
		gv.cy = anim::approach(gv.cy, gv.tcy, 10.0f32, dt, 0.5f32);
		if (gv.zoom != pz || gv.cx != px || gv.cy != py) {
			moving = true;
		};
	};
	const z = gv.zoom;

	compute_frames(gv);

	// Cards on the screen (everything else is skipped from here on).
	delete(gv.vis[..]);
	for (let i = 0z; i < len(gv.g.nodes); i += 1) {
		const n = &gv.g.nodes[i];
		if (n.hidden) {
			continue;
		};
		const x = to_sx(gv, n.x - n.w / 2.0f32);
		const y = to_sy(gv, n.y - n.h / 2.0f32);
		if (x > gv.ax + gv.aw || y > gv.ay + gv.ah || x + n.w * z < gv.ax || y + n.h * z < gv.ay) {
			continue;
		};
		append(gv.vis, i)!;
	};

	// Hover.
	gv.has_hover = false;
	if (gv.drag == drag_kind::NONE && !ui_modal(u) && in_area(gv, u.mx, u.my) && z >= CARD_ZOOM) {
		match (card_at(gv, u.mx, u.my)) {
		case let i: size =>
			gv.has_hover = true;
			gv.hover = i;
		case void => void;
		};
	};
	const has_hot = gv.has_sel || gv.has_hover;
	const hot = if (gv.has_sel) gv.sel else gv.hover;

	// Neighbours of the focused card (one pass over the links).
	if (len(gv.near) != len(gv.g.nodes)) {
		free(gv.near);
		gv.near = [];
	};
	if (len(gv.near) != len(gv.g.nodes)) {
		gv.near = alloc([false...], len(gv.g.nodes))!;
	};
	for (let i = 0z; i < len(gv.near); i += 1) {
		gv.near[i] = false;
	};
	if (has_hot) {
		gv.near[hot] = true;
		const ls = graph::links_of(&gv.g, hot);
		for (let k = 0z; k < len(ls); k += 1) {
			const ed = gv.g.edges[ls[k]];
			gv.near[if (ed.from == hot) ed.to else ed.from] = true;
		};
	};

	const clip = irect { x = gv.ax: int, y = gv.ay: int, w = gv.aw: int, h = gv.ah: int };
	sdl_set_render_clip_rect(ren, &clip);

	// Dotted grid.
	const step_w = 64.0f32 * gv.scale;
	let gs = step_w * z;
	for (gs < 22.0f32) {
		gs *= 2.0f32;
	};
	const dot = 1.6f32 * gv.scale;
	const gx0 = to_sx(gv, 0.0f32);
	const gy0 = to_sy(gv, 0.0f32);
	let sx = gx0 - math::floorf64(((gx0 - gv.ax) / gs): f64): f32 * gs;
	for (sx < gv.ax + gv.aw) {
		let sy = gy0 - math::floorf64(((gy0 - gv.ay) / gs): f64): f32 * gs;
		for (sy < gv.ay + gv.ah) {
			gquad(gv, sx - dot / 2.0f32, sy, sx + dot / 2.0f32, sy, dot / 2.0f32, th.fg, 0.10f32);
			sy += gs;
		};
		sx += gs;
	};
	// all dots in one draw call
	flush_edges(gv, ren);

	draw_group_boxes(a, full, th);
	draw_frame_boxes(a, full, th);

	// Links: every card link when few cards are on screen, otherwise arrows between files
	// plus the links of the focused card.
	const detail = (len(gv.vis) <= DETAIL_CARDS && z >= CARD_ZOOM) || gv.g.focused;
	// The file whose links matter: the one of the focused card, or a selected frame.
	let hot_file = 0z;
	let has_hot_file = false;
	if (has_hot) {
		hot_file = gv.g.nodes[hot].file;
		has_hot_file = true;
	} else if (gv.has_fsel) {
		hot_file = gv.fsel;
		has_hot_file = true;
	};
	if (!detail) {
		draw_file_edges(gv, th, ren, has_hot_file, hot_file);
	};
	draw_card_edges(gv, th, ren, detail, has_hot, hot);

	// Cards: all boxes in one draw call, then all text in one call per atlas page.
	// The dimmed ones first, the focused ones on top.
	let lod = code_lod::BOX;
	if (z >= TEXT_ZOOM) {
		lod = code_lod::TEXT;
	} else if (gv.g_lh * z >= 3.0f32 && len(gv.vis) <= RUN_CARDS) {
		lod = code_lod::RUNS;
	} else if (gv.g_lh * z >= 1.4f32) {
		lod = code_lod::LINES;
	};
	if (z >= CARD_ZOOM) {
		for (let k = 0z; k < len(gv.vis); k += 1) {
			const i = gv.vis[k];
			if ((gv.has_sel && gv.sel == i) || (gv.editing && gv.edit_node == i)) {
				continue;
			};
			card_box(a, th, i, has_hot && !gv.near[i], lod);
		};
		bflush(&gv.sb, ren, null);
		for (let k = 0z; k < len(gv.vis); k += 1) {
			const i = gv.vis[k];
			if ((gv.has_sel && gv.sel == i) || (gv.editing && gv.edit_node == i)) {
				continue;
			};
			card_text(a, full, th, i, has_hot && !gv.near[i], lod);
		};
		flush_text(gv, ren);
		if (gv.has_sel && !gv.g.nodes[gv.sel].hidden && !(gv.editing && gv.edit_node == gv.sel)) {
			draw_card(a, full, th, gv.sel, false, lod);
		};
	};
	let ed_pace = pace { animating = false, wake_ms = 1000 };
	if (gv.editing) {
		draw_card(a, full, th, gv.edit_node, false, lod);
		const n = &gv.g.nodes[gv.edit_node];
		const hh = gv.g_lh + 12.0f32 * gv.scale;
		const x = to_sx(gv, n.x - n.w / 2.0f32) + 6.0f32 * gv.scale;
		const y = to_sy(gv, n.y - n.h / 2.0f32) + hh + 4.0f32 * gv.scale;
		const w = n.w * gv.zoom - 12.0f32 * gv.scale;
		const h = n.h * gv.zoom - hh - 10.0f32 * gv.scale;
		if (gv.ex > 0.6f32 && w > 80.0f32 && h > 40.0f32) {
			gv.edcv = canvas {
				ren = ren, font = a.efont, ox = x, oy = y, w = w, h = h,
				lh = ttf_get_font_line_skip(a.efont): f32, scale = gv.scale,
			};
			rrect(u, ren, x, y, w, h, 8.0f32 * gv.scale, mix(th.bg, th.fg, 0.03f32), 0.98f32);
			ed_pace = view_frame(&gv.edv, &gv.edcv, &gv.ed, th, now_ns, idle_ms);
			sdl_set_render_clip_rect(ren, &clip);
		};
	};
	draw_frame_labels(a, full, th);
	draw_group_labels(a, full, th);
	sdl_set_render_clip_rect(ren, null);

	draw_overlay(a, full, th);

	if (gv.perf) {
		gv.perf_ns += sdl_get_ticks_ns() - t0;
		gv.perf_n += 1;
		if (gv.perf_n >= 30) {
			fmt::errorfln("graph: {:.2} ms/frame, zoom {:.2}, cards on screen {}, detail {}, new rows {}",
				(gv.perf_ns: f64) / 30.0f64 / 1.0e6f64, z, len(gv.vis), detail, gv.created - created0)!;
			gv.perf_n = 0;
			gv.perf_ns = 0;
		};
	};
	return pace {
		animating = moving || gv.row_wait || ed_pace.animating || gv.ex > 0.0f32 && gv.ex < 0.995f32 && gv.editing,
		wake_ms = ed_pace.wake_ms,
	};
};

fn plain_lang() *const syntax::lang = syntax::detect("a.txt");

// ---- node editor ----

fn ted(a: *app) *editor::editor = {
	if (a.gv.active && a.gv.editing) {
		return &a.gv.ed;
	};
	return &cur(a).ed;
};

fn tlang(a: *app) *const syntax::lang = {
	if (a.gv.active && a.gv.editing) {
		return a.gv.edv.lang;
	};
	return a.v.lang;
};

// Index of the open document for path; opens it in the background (no tab switch) if needed.
fn doc_for(a: *app, path: str) (size | void) = {
	const di = find_doc(a, path);
	if (di < len(a.docs)) {
		return di;
	};
	match (open_editor(path)) {
	case let e: editor::editor =>
		append(a.docs, new_doc(e, path))!;
		return len(a.docs) - 1;
	case void =>
		return;
	};
};

fn edit_open(a: *app, i: size) void = {
	const gv = &a.gv;
	if (gv.editing) {
		edit_close(a, true);
	};
	if (i >= len(gv.g.nodes)) {
		return;
	};
	const n = &gv.g.nodes[i];
	const path = gv.g.files[n.file].path;
	const text = graph::node_text(&gv.g, i);
	let copy: []u8 = [];
	append(copy, text...)!;
	editor::finish(&gv.ed);
	gv.ed = editor::new(buffer::from_bytes(copy));
	gv.ed.crlf = editor::looks_crlf(copy);
	gv.ed.indent = editor::detect_indent(copy);
	view_reset(&gv.edv);
	view_set_lang(&gv.edv, path);
	if (len(gv.edit_path) > 0) {
		free(gv.edit_path);
	};
	gv.edit_path = strings::dup(path)!;
	if (len(gv.edit_name) > 0) {
		free(gv.edit_name);
	};
	gv.edit_name = strings::dup(n.name)!;
	gv.editing = true;
	gv.edit_node = i;
	gv.has_sel = true;
	gv.sel = i;
	gv.ex = 0.0f32;
	graph::reheat(&gv.g);
};

// Writes the edited text back into the document of its file (one undo step there).
fn edit_commit(a: *app) void = {
	const gv = &a.gv;
	if (!gv.editing || !gv.ed.modified) {
		return;
	};
	const fi = match (graph::find_file(&gv.g, gv.edit_path)) {
	case let f: size =>
		yield f;
	case void =>
		return;
	};
	// The node may have moved in the file while editing: look it up again by name.
	const ni = match (graph::find_node(&gv.g, gv.edit_path, gv.edit_name)) {
	case let i: size =>
		yield i;
	case void =>
		return;
	};
	const di = match (doc_for(a, gv.edit_path)) {
	case let d: size =>
		yield d;
	case void =>
		say(a, "Could not open the file to apply the change");
		return;
	};
	const n = gv.g.nodes[ni];
	const text = buffer::to_bytes(&gv.ed.buf);
	defer free(text);
	editor::replace_text(&a.docs[di].ed, n.start, n.end - n.start, text);
	editor::mark_saved(&gv.ed);
	const now = buffer::to_bytes(&a.docs[di].ed.buf);
	defer free(now);
	graph::reindex_file(&gv.g, fi, now);
	build_cards(gv);
	// Keep the card open on the same symbol if it still exists.
	match (graph::find_node(&gv.g, gv.edit_path, gv.edit_name)) {
	case let i: size =>
		gv.edit_node = i;
		gv.sel = i;
		gv.has_sel = true;
	case void =>
		gv.editing = false;
		gv.has_sel = false;
	};
};

fn edit_close(a: *app, commit: bool) void = {
	const gv = &a.gv;
	if (!gv.editing) {
		return;
	};
	if (commit) {
		edit_commit(a);
	};
	gv.editing = false;
	graph::reheat(&gv.g);
	gv.tzoom = gv.zoom;
	gv.tcx = gv.cx;
	gv.tcy = gv.cy;
};

// Restores the card size after editing (called when the animation is over).
fn restore_sizes(gv: *gview) void = {
	for (let i = 0z; i < len(gv.cards) && i < len(gv.g.nodes); i += 1) {
		if (gv.editing && gv.edit_node == i) {
			continue;
		};
		gv.g.nodes[i].w = gv.cards[i].w;
		gv.g.nodes[i].h = gv.cards[i].h;
	};
};

// Opens the selected symbol in a normal tab, with the cursor on its name.
fn open_in_tab(a: *app, i: size) void = {
	const gv = &a.gv;
	if (i >= len(gv.g.nodes)) {
		return;
	};
	edit_close(a, true);
	const path = gv.g.files[gv.g.nodes[i].file].path;
	const at = gv.g.nodes[i].name_at;
	if (!load_document(a, strings::dup(path)!)) {
		return;
	};
	const ed = &cur(a).ed;
	editor::set_cursor(ed, if (at <= ed.buf.length) at else 0z, false);
	graph_leave(a);
};

// ---- input ----

fn graph_toggle(a: *app) void = {
	if (a.gv.active) {
		graph_leave(a);
	} else {
		graph_enter(a);
	};
};

// After the set of shown cards changed: drop a selection that is gone and show everything.
fn after_view_change(gv: *gview) void = {
	if (gv.has_sel && gv.g.nodes[gv.sel].hidden) {
		gv.has_sel = false;
	};
	if (gv.has_fsel && !gv.frames[gv.fsel].shown) {
		gv.has_fsel = false;
	};
	gv.has_hover = false;
	gv.autofit = true;
	compute_frames(gv);
	fit_camera(gv);
};

fn graph_action(a: *app, act: action) void = {
	const gv = &a.gv;
	switch (act) {
	case action::GRAPH =>
		graph_toggle(a);
	case action::GRAPH_FIT =>
		edit_close(a, true);
		gv.autofit = true;
		fit_camera(gv);
	case action::GRAPH_RELAYOUT =>
		edit_close(a, true);
		for (let i = 0z; i < len(gv.g.nodes); i += 1) {
			gv.g.nodes[i].pinned = false;
			gv.g.nodes[i].placed = false;
		};
		graph::place_new(&gv.g);
		graph::refresh(&gv.g);
		after_view_change(gv);
	case action::GRAPH_REFRESH =>
		graph_build(a);
	case action::GRAPH_FOCUS =>
		edit_close(a, true);
		if (gv.g.focused) {
			graph::clear_focus(&gv.g);
		} else if (gv.has_sel) {
			graph::set_focus(&gv.g, gv.sel, gv.g.depth, gv.g.dir);
		};
		after_view_change(gv);
	case action::GRAPH_DEPTH =>
		edit_close(a, true);
		gv.g.depth = gv.g.depth % 3 + 1;
		graph::refresh(&gv.g);
		after_view_change(gv);
	case action::GRAPH_DIR =>
		edit_close(a, true);
		gv.g.dir = (gv.g.dir + 1) % 3;
		graph::refresh(&gv.g);
		after_view_change(gv);
	case action::GRAPH_TESTS =>
		edit_close(a, true);
		graph::set_filters(&gv.g, !gv.g.hide_tests, gv.g.kinds);
		after_view_change(gv);
	case action::GRAPH_KINDS =>
		edit_close(a, true);
		graph::set_filters(&gv.g, gv.g.hide_tests, (gv.g.kinds + 1) % 3);
		after_view_change(gv);
	case action::GRAPH_COLOR =>
		gv.color_file = !gv.color_file;
	case action::GRAPH_LAYOUT =>
		edit_close(a, true);
		graph::set_by_folders(&gv.g, !gv.g.by_folders);
		after_view_change(gv);
	case action::GRAPH_OPEN =>
		if (gv.has_sel) {
			open_in_tab(a, gv.sel);
		};
	case action::GRAPH_EDIT =>
		if (gv.has_sel) {
			edit_open(a, gv.sel);
		};
	case => void;
	};
};

// Keys in graph mode.
fn graph_key(a: *app, k: key_event) bool = {
	const gv = &a.gv;
	const ctrl = (k.mods & KMOD_CTRL) != 0;
	if (k.key == SDLK_ESCAPE) {
		if (gv.editing) {
			edit_close(a, true);
		} else if (gv.has_sel) {
			gv.has_sel = false;
		} else {
			graph_leave(a);
		};
		return true;
	};
	if (ctrl && is_letter(k.key, SDLK_S) && gv.editing) {
		edit_commit(a);
		if (doc_for(a, gv.edit_path) is size) {
			const di = find_doc(a, gv.edit_path);
			if (di < len(a.docs) && save(&a.docs[di].ed, a.docs[di].path)) {
				say(a, "Saved");
			};
		};
		return true;
	};
	if (ctrl && k.key == SDLK_RETURN) {
		if (gv.has_sel) {
			open_in_tab(a, gv.sel);
		};
		return true;
	};
	if (gv.editing) {
		return false;
	};
	if (!ctrl && k.key == SDLK_RETURN && gv.has_sel) {
		edit_open(a, gv.sel);
		return true;
	};
	if (!ctrl && is_letter(k.key, SDLK_T)) {
		graph_action(a, action::GRAPH_TESTS);
		return true;
	};
	if (!ctrl && is_letter(k.key, SDLK_K)) {
		graph_action(a, action::GRAPH_KINDS);
		return true;
	};
	if (!ctrl && is_letter(k.key, SDLK_C)) {
		graph_action(a, action::GRAPH_COLOR);
		return true;
	};
	if (!ctrl && is_letter(k.key, SDLK_L)) {
		graph_action(a, action::GRAPH_LAYOUT);
		return true;
	};
	if (!ctrl && gv.g.focused && is_letter(k.key, SDLK_D)) {
		graph_action(a, action::GRAPH_DIR);
		return true;
	};
	if (!ctrl && gv.g.focused && (k.key == SDLK_1 || k.key == SDLK_2 || k.key == SDLK_3)) {
		gv.g.depth = (k.key - SDLK_1): size + 1;
		graph::refresh(&gv.g);
		after_view_change(gv);
		return true;
	};
	if (!ctrl && k.key == SDLK_SPACE) {
		graph_action(a, action::GRAPH_FOCUS);
		return true;
	};
	if (!ctrl && is_letter(k.key, SDLK_F)) {
		graph_action(a, action::GRAPH_FIT);
		return true;
	};
	if (!ctrl && is_letter(k.key, SDLK_R)) {
		graph_action(a, action::GRAPH_RELAYOUT);
		return true;
	};
	if (!ctrl && (k.key == SDLK_EQUALS || k.key == SDLK_PLUS)) {
		zoom_graph(gv, 1.25f32, gv.ax + gv.aw / 2.0f32, gv.ay + gv.ah / 2.0f32);
		return true;
	};
	if (!ctrl && k.key == SDLK_MINUS) {
		zoom_graph(gv, 0.8f32, gv.ax + gv.aw / 2.0f32, gv.ay + gv.ah / 2.0f32);
		return true;
	};
	return false;
};

// Zooms around a screen point; the camera glides there.
fn zoom_graph(gv: *gview, f: f32, sx: f32, sy: f32) void = {
	let z = gv.tzoom * f;
	if (z < MIN_ZOOM) {
		z = MIN_ZOOM;
	};
	if (z > MAX_ZOOM) {
		z = MAX_ZOOM;
	};
	// Keep the world point under the cursor fixed (computed for the target camera).
	const wx = (sx - gv.ax - gv.aw / 2.0f32) / gv.tzoom + gv.tcx;
	const wy = (sy - gv.ay - gv.ah / 2.0f32) / gv.tzoom + gv.tcy;
	gv.tzoom = z;
	gv.tcx = wx - (sx - gv.ax - gv.aw / 2.0f32) / z;
	gv.tcy = wy - (sy - gv.ay - gv.ah / 2.0f32) / z;
};

fn graph_wheel(a: *app, dy: f32, ctrl: bool) void = {
	const gv = &a.gv;
	gv.autofit = false;
	if (gv.editing) {
		const n = &gv.g.nodes[gv.edit_node];
		const x0 = to_sx(gv, n.x - n.w / 2.0f32);
		const y0 = to_sy(gv, n.y - n.h / 2.0f32);
		if (a.u.mx >= x0 && a.u.mx < x0 + n.w * gv.zoom && a.u.my >= y0 && a.u.my < y0 + n.h * gv.zoom) {
			view_wheel(&gv.edv, 0.0f32, dy, gv.edcv.lh);
			return;
		};
	};
	void;
	let f = 1.15f32;
	if (dy < 0.0f32) {
		f = 1.0f32 / 1.15f32;
	};
	zoom_graph(gv, f, a.u.mx, a.u.my);
	if (ctrl) {
		void;
	};
};

// Is the point inside the code area of the edited card?
fn in_editor_card(gv: *gview, x: f32, y: f32) bool = {
	if (!gv.editing) {
		return false;
	};
	const n = &gv.g.nodes[gv.edit_node];
	const x0 = to_sx(gv, n.x - n.w / 2.0f32);
	const y0 = to_sy(gv, n.y - n.h / 2.0f32);
	const hh = (gv.g_lh + 12.0f32 * gv.scale) * gv.zoom;
	return x >= x0 && x < x0 + n.w * gv.zoom && y >= y0 + hh && y < y0 + n.h * gv.zoom;
};

fn graph_down(a: *app, x: f32, y: f32, clicks: u8, button: u8) void = {
	const gv = &a.gv;
	gv.autofit = false;
	a.last_input = sdl_get_ticks();
	if (button != 1) {
		gv.drag = drag_kind::PAN;
		gv.last_x = x;
		gv.last_y = y;
		return;
	};
	if (in_editor_card(gv, x, y) && gv.edcv.w > 1.0f32) {
		const pos = view_hit(&gv.edv, &gv.edcv, &gv.ed, x, y);
		if (clicks >= 3) {
			editor::select_line(&gv.ed, pos);
		} else if (clicks == 2) {
			editor::select_word(&gv.ed, pos);
		} else {
			editor::set_cursor(&gv.ed, pos, (sdl_get_mod_state() & KMOD_SHIFT) != 0);
			gv.drag = drag_kind::TEXT;
		};
		return;
	};
	match (card_at(gv, x, y)) {
	case let i: size =>
		if (gv.editing && gv.edit_node != i) {
			edit_close(a, true);
		};
		if (clicks >= 2) {
			edit_open(a, i);
			return;
		};
		gv.has_sel = true;
		gv.sel = i;
		gv.has_fsel = false;
		gv.drag = drag_kind::NODE;
		gv.drag_node = i;
		gv.grab_x = to_wx(gv, x) - gv.g.nodes[i].x;
		gv.grab_y = to_wy(gv, y) - gv.g.nodes[i].y;
		gv.moved = false;
		gv.dragged = false;
	case void =>
		if (gv.editing) {
			edit_close(a, true);
		};
		gv.has_sel = false;
		gv.has_fsel = false;
		// The title strip of a file frame drags the whole file.
		for (let i = len(gv.frames); i > 0; i -= 1) {
			const f = &gv.frames[i - 1];
			if (f.shown && x >= f.hx0 && x < f.hx1 && y >= f.hy0 && y < f.hy1) {
				gv.drag = drag_kind::FILE;
				gv.drag_file = i - 1;
				gv.has_fsel = true;
				gv.fsel = i - 1;
				gv.last_x = x;
				gv.last_y = y;
				gv.dragged = false;
				graph::hold(&gv.g, i - 1);
				return;
			};
		};
		gv.drag = drag_kind::PAN;
		gv.last_x = x;
		gv.last_y = y;
	};
};

fn graph_move(a: *app, x: f32, y: f32) void = {
	const gv = &a.gv;
	switch (gv.drag) {
	case drag_kind::PAN =>
		const dx = (x - gv.last_x) / gv.zoom;
		const dy = (y - gv.last_y) / gv.zoom;
		gv.cx -= dx;
		gv.cy -= dy;
		gv.tcx = gv.cx;
		gv.tcy = gv.cy;
		gv.tzoom = gv.zoom;
		gv.last_x = x;
		gv.last_y = y;
	case drag_kind::NODE =>
		const n = &gv.g.nodes[gv.drag_node];
		n.x = to_wx(gv, x) - gv.grab_x;
		n.y = to_wy(gv, y) - gv.grab_y;
		n.vx = 0.0f32;
		n.vy = 0.0f32;
		n.pinned = true;
		gv.moved = true;
		gv.dragged = true;
	case drag_kind::FILE =>
		const dx = (x - gv.last_x) / gv.zoom;
		const dy = (y - gv.last_y) / gv.zoom;
		graph::move_file(&gv.g, gv.drag_file, dx, dy);
		gv.last_x = x;
		gv.last_y = y;
		gv.dragged = true;
	case drag_kind::TEXT =>
		if (gv.editing) {
			const pos = view_hit(&gv.edv, &gv.edcv, &gv.ed, x, y);
			editor::set_cursor(&gv.ed, pos, true);
			a.last_input = sdl_get_ticks();
		};
	case => void;
	};
};

fn graph_up(a: *app) void = {
	const gv = &a.gv;
	if ((gv.drag == drag_kind::FILE || gv.drag == drag_kind::NODE) && gv.dragged) {
		// Let the other frames make room, gently.
		graph::settle(&gv.g);
	};
	graph::release(&gv.g);
	gv.dragged = false;
	gv.drag = drag_kind::NONE;
};

// Mouse cursor shape for the graph, given what the interface would use.
fn graph_cursor(a: *app, base: u32) u32 = {
	const gv = &a.gv;
	if (base != CURSOR_TEXT) {
		return base;
	};
	if (gv.drag == drag_kind::PAN || gv.drag == drag_kind::NODE || gv.drag == drag_kind::FILE) {
		return 9;
	};
	if (in_editor_card(gv, a.u.mx, a.u.my)) {
		return CURSOR_TEXT;
	};
	if (gv.has_hover) {
		return CURSOR_POINTER;
	};
	return CURSOR_DEFAULT;
};
