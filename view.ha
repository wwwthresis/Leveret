// Editor rendering and all animations.

use buffer;
use bytes;
use editor;
use types::c;

def MARGIN_X: f32 = 40.0;
def MARGIN_Y: f32 = 40.0;
def CARET_W: f32 = 2.0;
// When displayed, a tab is replaced with this many spaces.
def TAB_WIDTH: size = 4;

const fg: color = color { r = 220, g = 224, b = 240, a = 255 };

type row_cache = struct {
	// Text the row texture was built from.
	text: []u8,
	tex: nullable *opaque,
	w: f32,
	h: f32,
	valid: bool,
};

type view = struct {
	rows: []row_cache,
	// Working buffers, so memory is not allocated on every frame.
	raw: []u8,
	scratch: []u8,
	// First visible line.
	top: size,
	// Horizontal scroll in pixels.
	scroll_x: f32,
};

fn view_new() view = view {
	rows = [],
	raw = [],
	scratch = [],
	top = 0,
	scroll_x = 0.0,
};

// Frees textures and memory; call while the renderer is alive.
fn view_finish(v: *view) void = {
	for (let i = 0z; i < len(v.rows); i += 1) {
		drop_texture(&v.rows[i]);
		free(v.rows[i].text);
	};
	free(v.rows);
	free(v.raw);
	free(v.scratch);
};

// How many lines fit in a window of height win_h.
fn visible_rows(win_h: f32, lh: f32) size = {
	const avail = win_h - 2.0 * MARGIN_Y;
	if (avail < lh) {
		return 1;
	};
	return (avail / lh): size;
};

fn drop_texture(row: *row_cache) void = {
	match (row.tex) {
	case let t: *opaque =>
		sdl_destroy_texture(t);
	case null => void;
	};
	row.tex = null;
	row.w = 0.0;
	row.h = 0.0;
};

// Resizes the row cache to the number of visible lines.
fn fit_rows(v: *view, n: size) void = {
	for (len(v.rows) > n) {
		const last = len(v.rows) - 1;
		drop_texture(&v.rows[last]);
		free(v.rows[last].text);
		delete(v.rows[last]);
	};
	for (len(v.rows) < n) {
		append(v.rows, row_cache {
			text = [],
			tex = null,
			w = 0.0,
			h = 0.0,
			valid = false,
		})!;
	};
};

// ---- text ----

// Prepares text for display: tab -> spaces, a trailing '\r' (CRLF) is dropped.
fn fill_scratch(v: *view, src: []u8) void = {
	delete(v.scratch[..]);
	let n = len(src);
	if (n > 0 && src[n - 1] == 13) {
		n -= 1;
	};
	for (let i = 0z; i < n; i += 1) {
		if (src[i] == 9) {
			for (let k = 0z; k < TAB_WIDTH; k += 1) {
				append(v.scratch, 32u8)!;
			};
		} else {
			append(v.scratch, src[i])!;
		};
	};
};

// Text width in pixels.