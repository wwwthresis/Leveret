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
