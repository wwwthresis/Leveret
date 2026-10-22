// Editor rendering and all animations.

use anim;
use buffer;
use bytes;
use editor;
use search;
use syntax;
use theme;
use types::c;

def MARGIN_X: f32 = 40.0;
def MARGIN_Y: f32 = 40.0;
def CARET_W: f32 = 2.0;
// When displayed, a tab is replaced with this many spaces.
def TAB_WIDTH: size = 4;

// Animation speeds (1/s) and durations (s).
def SCROLL_RATE: f32 = 16.0;
def SCROLL_X_RATE: f32 = 20.0;
def SLIDE_RATE: f32 = 26.0;
def VSHIFT_RATE: f32 = 18.0;
def POP_SECONDS: f32 = 0.16;
def MASCOT_RATE: f32 = 5.0;

// Position of the cursor corners within its cell: top-left, top-right, bottom-right, bottom-left.
const CORNER_U: [4]f32 = [0.0, 1.0, 1.0, 0.0];
const CORNER_V: [4]f32 = [0.0, 0.0, 1.0, 1.0];

type point = struct {
	x: f32,
	y: f32,
};

// Texture cache for one line of text.
type pspan = struct {
	x0: f32,
	x1: f32,
	kind: u8,
};

type row_cache = struct {
	// Line number in the buffer for which the texture was built.
	line: size,
	// Displayed text (with tabs replaced), the texture was built from it.
	text: []u8,
	tex: nullable *opaque,
	w: f32,
	h: f32,
	valid: bool,
	// Colored pieces covering the whole row, and the lexer state the row was built with.
	spans: []pspan,
	sstate: u8,
};

// Everything needed to draw one frame, except the animation state.
type canvas = struct {
	ren: *opaque,
	font: *opaque,
	// Editor area in pixels: top-left corner and size.
	ox: f32,
	oy: f32,
	w: f32,
	h: f32,
	// Line height in pixels.
	lh: f32,
	// UI scale (the window's Wayland scale).
	scale: f32,
};

// What the view reports to the main loop after a frame.
type pace = struct {
	// Something is still moving: the next frame is needed immediately.
	animating: bool,
	// If nothing is moving: after how many ms a redraw is needed (blinking).
	wake_ms: u32,
};

type view = struct {
	// Ring of line caches: line n lives in rows[n % len(rows)].
	rows: []row_cache,
	// Working buffers, so memory is not allocated on every frame.
	raw: []u8,
	scratch: []u8,
	verts: []vertex,

	// Syntax highlighting: language, lexer state at the start of each line
	// (first states_n lines are known) and a scratch span list.
	lang: *const syntax::lang,
	states: []u8,
	states_n: size,
	tmp: []syntax::span,

	// Text being searched for (matches are highlighted) and a copy of the current line.
	find_query: []u8,
	fline: []u8,

	// Scroll in pixels (world coordinates) and its target.
	scroll_x: f32,
	scroll_y: f32,
	target_x: f32,
	target_y: f32,
	// Scroll offset over the last frame: the blur is computed from it.
	blur_dy: f32,

	// Cursor: four corners, their velocities and opacities, the current target.
	caret: []point,
	caret_rate: []f32,
	caret_alpha: []f32,
	goal: point,
	have_goal: bool,
	last_cur: size,

	// Animation of the last edit (see register_change).
	seen_serial: u64,
	fx_on: bool,
	fx_line: size,
	// Range of new characters in the line (pixels from the start of the line).
	fx_x0: f32,
	fx_x1: f32,
	// Progress of the new characters appearing, 0..1.
	fx_pop: f32,
	// Horizontal offset of the text to the right of the new characters (tends to 0).
	fx_slide: f32,
	// Vertical offset of the lines starting from fx_vline (tends to 0).
	fx_vline: size,
	fx_vshift: f32,

	last_ns: u64,

	// Line number digits '0'..'9' as white textures (colored at draw time) and their size.
	digits: [10]nullable *opaque,
	digit_w: f32,
	digit_h: f32,

	mascot: nullable *opaque,
	// Mascot height relative to its width.
	mascot_aspect: f32,
	// 0 means the mascot is in the corner, 1 means centered in the empty window.
	mascot_k: f32,
};

fn view_new() view = {
	let caret: []point = [];
	let rate: []f32 = [];
	let alpha: []f32 = [];
	for (let i = 0z; i < 4; i += 1) {
		append(caret, point { x = 0.0, y = 0.0 })!;
		append(rate, anim::TRAIL_FAST)!;
		append(alpha, 1.0f32)!;
	};
	return view {
		rows = [],
		raw = [],
		scratch = [],
		verts = [],
		lang = syntax::plain(),
		states = [],
		states_n = 0,
		tmp = [],
		find_query = [],
		fline = [],
		scroll_x = 0.0,
		scroll_y = 0.0,
		target_x = 0.0,
		target_y = 0.0,
		blur_dy = 0.0,
		caret = caret,
		caret_rate = rate,
		caret_alpha = alpha,
		goal = point { x = 0.0, y = 0.0 },
		have_goal = false,
		last_cur = 0,
		seen_serial = 0,
		fx_on = false,
		fx_line = 0,
		fx_x0 = 0.0,
		fx_x1 = 0.0,
		fx_pop = 1.0,
		fx_slide = 0.0,
		fx_vline = 0,
		fx_vshift = 0.0,
		last_ns = 0,
		digits = [null...],
		digit_w = 0.0,
		digit_h = 0.0,
		mascot = null,
		mascot_aspect = 1.0,
		mascot_k = 0.0,
	};
};

// Hands the mascot texture to the view (may be null).
fn view_set_mascot(v: *view, tex: nullable *opaque) void = {
	v.mascot = tex;
	match (tex) {
	case let t: *opaque =>
		let w = 0.0f32;
		let h = 0.0f32;
		sdl_get_texture_size(t, &w, &h);
		if (w > 0.0) {
			v.mascot_aspect = h / w;
		};
	case null => void;
	};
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

// Drops all line textures (the color or font size changed).
fn drop_digits(v: *view) void = {
	for (let i = 0z; i < len(v.digits); i += 1) {
		match (v.digits[i]) {
		case let t: *opaque =>
			sdl_destroy_texture(t);
		case null => void;
		};
		v.digits[i] = null;
	};
};

fn view_invalidate(v: *view) void = {
	drop_digits(v);
	for (let i = 0z; i < len(v.rows); i += 1) {
		drop_texture(&v.rows[i]);
		v.rows[i].valid = false;
	};
};

// Frees textures and memory.
fn view_finish(v: *view) void = {
	drop_digits(v);
	for (let i = 0z; i < len(v.rows); i += 1) {
		drop_texture(&v.rows[i]);
		free(v.rows[i].text);
		free(v.rows[i].spans);
	};
	match (v.mascot) {
	case let t: *opaque =>
		sdl_destroy_texture(t);
	case null => void;
	};
	free(v.rows);
	free(v.raw);
	free(v.scratch);
	free(v.verts);
	free(v.states);
	free(v.tmp);
	free(v.find_query);
	free(v.fline);
	free(v.caret);
	free(v.caret_rate);
	free(v.caret_alpha);
};

fn visible_rows(cv: *canvas) size = {
	const avail = cv.h - 2.0f32 * MARGIN_Y * cv.scale;
	if (avail < cv.lh) {
		return 1;
	};
	return (avail / cv.lh): size;
};

// Adjusts the size of the cache ring.
fn fit_rows(v: *view, n: size) void = {
	if (len(v.rows) == n) {
		return;
	};
	for (let i = 0z; i < len(v.rows); i += 1) {
		drop_texture(&v.rows[i]);
		free(v.rows[i].text);
		free(v.rows[i].spans);
	};
	delete(v.rows[..]);
	for (let i = 0z; i < n; i += 1) {
		append(v.rows, row_cache {
			line = 0,
			text = [],
			tex = null,
			w = 0.0,
			h = 0.0,
			valid = false,
			spans = [],
			sstate = 0,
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
fn text_width(font: *opaque, s: []u8) f32 = {
	if (len(s) == 0) {
		return 0.0;
	};
	let w: int = 0;
	let h: int = 0;
	if (!ttf_get_string_size(font, &s[0]: *const c::char, len(s), &w, &h)) {
		return 0.0;
	};
	return w: f32;
};

// Rebuilds the row texture if the text changed.
fn refresh_row(v: *view, ren: *opaque, font: *opaque, r: size, src: []u8) void = {
	let row = &v.rows[r];
	if (row.valid && bytes::equal(row.text, src)) {
		return;
	};
	drop_texture(row);
	delete(row.text[..]);
	append(row.text, src...)!;
	row.valid = true;
	if (len(src) == 0) {
		return;
	};

	match (ttf_render_text_blended(font, &src[0]: *const c::char, len(src), fg)) {
	case let s: *opaque =>
		row.tex = sdl_create_texture_from_surface(ren, s);
		sdl_destroy_surface(s);
	case null => void;
	};
	match (row.tex) {
	case let t: *opaque =>
		sdl_get_texture_size(t, &row.w, &row.h);
	case null => void;
	};
};

// Width of buffer text [from, to), with the same replacements as when drawing.
fn prefix_width(v: *view, font: *opaque, b: *buffer::buffer, from: size, to: size) f32 = {
	delete(v.raw[..]);
	buffer::slice_into(b, from, to, &v.raw);
	fill_scratch(v, v.raw);
	return text_width(font, v.scratch);
};

// Draws a frame and scrolls so the caret stays in the window.
fn view_draw(
	v: *view,
	ren: *opaque,
	font: *opaque,
	ed: *editor::editor,
	win_w: f32,
	win_h: f32,
	lh: f32,
	caret_on: bool,
) void = {
	const b = &ed.buf;
	const rows = visible_rows(win_h, lh);
	const cur_line = buffer::line_of(b, ed.cur);

	// Vertical scroll.
	if (cur_line < v.top) {
		v.top = cur_line;
	};
	if (cur_line >= v.top + rows) {
		v.top = cur_line - rows + 1;
	};

	// Horizontal scroll: measure the text left of the caret.
	const cw = prefix_width(v, font, b, buffer::line_start(b, cur_line), ed.cur);
	const view_w = win_w - 2.0 * MARGIN_X;
	if (view_w < 10.0) {
		v.scroll_x = 0.0;
	} else if (cw < v.scroll_x) {
		v.scroll_x = cw;
	} else if (cw > v.scroll_x + view_w - CARET_W) {
		v.scroll_x = cw - view_w + CARET_W;
	};

	// Width of a space, used for the selected line break.
	let sp: [1]u8 = [32];
	const space_w = text_width(font, sp[..]);
	const (sel_lo, sel_hi) = editor::selection(ed);

	fit_rows(v, rows);

	sdl_set_render_draw_color(ren, 24, 26, 38, 255);
	sdl_render_clear(ren);

	// Keep text and caret off the margins when scrolled sideways.
	const clip = irect {
		x = MARGIN_X: int,
		y = 0,
		w = (win_w - 2.0 * MARGIN_X + CARET_W): int,
		h = win_h: int,
	};
	sdl_set_render_clip_rect(ren, &clip);

	for (let r = 0z; r < rows; r += 1) {
		const line = v.top + r;
		if (line >= buffer::line_count(b)) {
			// Row is past the end of the file: drop its cache.
			drop_texture(&v.rows[r]);
			v.rows[r].valid = false;
			continue;
		};

		const ls = buffer::line_start(b, line);
		const le = buffer::line_end(b, line);
		const y = MARGIN_Y + (r: f32) * lh;

		delete(v.raw[..]);
		buffer::slice_into(b, ls, le, &v.raw);
		fill_scratch(v, v.raw);
		refresh_row(v, ren, font, r, v.scratch);

		// Selection goes under the text. prefix_width touches the scratch buffers,
		// but the row text is already copied to the cache.
		if (sel_lo != sel_hi && sel_hi > ls && sel_lo <= le) {
			let a = ls;
			if (sel_lo > ls) {
				a = sel_lo;
			};
			let z = le;
			if (sel_hi < le) {
				z = sel_hi;
			};
			const x0 = prefix_width(v, font, b, ls, a);
			let x1 = prefix_width(v, font, b, ls, z);
			if (sel_hi > le) {
				x1 += space_w;
			};
			if (x1 > x0) {
				const sel = frect {
					x = MARGIN_X - v.scroll_x + x0,
					y = y,
					w = x1 - x0,
					h = lh,
				};
				sdl_set_render_draw_color(ren, 60, 72, 112, 255);
				sdl_render_fill_rect(ren, &sel);
			};
		};

		const row = &v.rows[r];
		match (row.tex) {
		case let t: *opaque =>
			const dst = frect {
				x = MARGIN_X - v.scroll_x,
				y = y,
				w = row.w,
				h = row.h,
			};
			sdl_render_texture(ren, t, null, &dst);
		case null => void;
		};
	};

	if (caret_on) {
		const caret = frect {
			x = MARGIN_X - v.scroll_x + cw,
			y = MARGIN_Y + ((cur_line - v.top): f32) * lh,
			w = CARET_W,
			h = lh,
		};
		sdl_set_render_draw_color(ren, 130, 170, 255, 255);
		sdl_render_fill_rect(ren, &caret);
	};

	sdl_set_render_clip_rect(ren, null);
	sdl_render_present(ren);
};
