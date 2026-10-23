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

fn prefix_width(v: *view, font: *opaque, b: *buffer::buffer, from: size, to: size) f32 = {
	delete(v.raw[..]);
	buffer::slice_into(b, from, to, &v.raw);
	fill_scratch(v, v.raw);
	return text_width(font, v.scratch);
};

// Rebuilds the row texture (white text) and its colored pieces when the line number, text or lexer
// state changed.
fn refresh_row(
	v: *view,
	ren: *opaque,
	font: *opaque,
	slot: size,
	line: size,
	src: []u8,
	st: u8,
) void = {
	let row = &v.rows[slot];
	if (row.valid && row.line == line && row.sstate == st && bytes::equal(row.text, src)) {
		return;
	};
	drop_texture(row);
	delete(row.text[..]);
	delete(row.spans[..]);
	append(row.text, src...)!;
	row.line = line;
	row.sstate = st;
	row.valid = true;
	if (len(src) == 0) {
		return;
	};

	const white = color { r = 255, g = 255, b = 255, a = 255 };
	match (ttf_render_text_blended(font, &src[0]: *const c::char, len(src), white)) {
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

	// Colored pieces: highlight, then measure the pixel position of each boundary.
	syntax::highlight_line(v.lang, st, src, &v.tmp);
	let pos = 0z;
	let px = 0.0f32;
	for (let i = 0z; i < len(v.tmp); i += 1) {
		const sp = v.tmp[i];
		if (sp.start > pos) {
			const x = text_width(font, src[..sp.start]);
			append(row.spans, pspan { x0 = px, x1 = x, kind = 0 })!;
			px = x;
			pos = sp.start;
		};
		const x = text_width(font, src[..sp.end]);
		append(row.spans, pspan { x0 = px, x1 = x, kind = (sp.kind: u8) })!;
		px = x;
		pos = sp.end;
	};
	if (pos < len(src)) {
		append(row.spans, pspan { x0 = px, x1 = row.w, kind = 0 })!;
	} else if (len(row.spans) > 0) {
		row.spans[len(row.spans) - 1].x1 = row.w;
	};
};

fn kind_color(th: *theme::theme, kind: u8) theme::rgb = th.syn[kind: size];

// Draws a piece of the texture [sx, sx+sw) at point (dx, dy) with opacity alpha.
fn blit(ren: *opaque, tex: *opaque, sx: f32, sw: f32, dx: f32, dy: f32, h: f32, alpha: u8) void = {
	if (sw <= 0.0) {
		return;
	};
	const src = frect { x = sx, y = 0.0, w = sw, h = h };
	const dst = frect { x = dx, y = dy, w = sw, h = h };
	sdl_set_texture_alpha_mod(tex, alpha);
	sdl_render_texture(ren, tex, &src, &dst);
};

// Draws the part [sx, sx + sw) of a row at (dx, dy), each colored piece in its syntax color.
fn blit_row(
	ren: *opaque,
	th: *theme::theme,
	row: *row_cache,
	tex: *opaque,
	sx: f32,
	sw: f32,
	dx: f32,
	dy: f32,
	alpha: u8,
) void = {
	if (len(row.spans) == 0) {
		sdl_set_texture_color_mod(tex, th.fg.r, th.fg.g, th.fg.b);
		blit(ren, tex, sx, sw, dx, dy, row.h, alpha);
		return;
	};
	const end = sx + sw;
	for (let i = 0z; i < len(row.spans); i += 1) {
		const p = row.spans[i];
		let a = p.x0;
		if (a < sx) {
			a = sx;
		};
		let z = p.x1;
		if (z > end) {
			z = end;
		};
		if (z <= a) {
			continue;
		};
		const c = kind_color(th, p.kind);
		sdl_set_texture_color_mod(tex, c.r, c.g, c.b);
		blit(ren, tex, a, z - a, dx + (a - sx), dy, row.h, alpha);
	};
};

// Syntax kind at pixel x of a row.
fn kind_at_x(row: *row_cache, x: f32) u8 = {
	for (let i = 0z; i < len(row.spans); i += 1) {
		if (x >= row.spans[i].x0 && x < row.spans[i].x1) {
			return row.spans[i].kind;
		};
	};
	return 0;
};

// Draws a line. k > 1 means motion blur (k copies along the path bdy).
fn draw_row(
	v: *view,
	ren: *opaque,
	th: *theme::theme,
	row: *row_cache,
	line: size,
	x: f32,
	y: f32,
	k: int,
	bdy: f32,
) void = {
	const t = match (row.tex) {
	case let t: *opaque =>
		yield t;
	case null =>
		return;
	};

	if (k > 1) {
		// The total brightness of the copies is roughly equal to the brightness of a single line.
		let a = (255.0f32 * 1.6f32) / (k: f32);
		if (a > 255.0f32) {
			a = 255.0f32;
		};
		for (let j = 0; j < k; j += 1) {
			const off = bdy * (j: f32) / (k: f32);
			blit_row(ren, th, row, t, 0.0, row.w, x, y + off, a: u8);
		};
		return;
	};

	const animated = v.fx_on && line == v.fx_line
		&& (v.fx_pop < 1.0f32 || anim::absf(v.fx_slide) > 0.05f32);
	if (!animated) {
		blit_row(ren, th, row, t, 0.0, row.w, x, y, 255);
		return;
	};

	let x0 = v.fx_x0;
	if (x0 < 0.0) {
		x0 = 0.0;
	};
	if (x0 > row.w) {
		x0 = row.w;
	};
	let x1 = v.fx_x1;
	if (x1 < x0) {
		x1 = x0;
	};
	if (x1 > row.w) {
		x1 = row.w;
	};

	// Before the edit: stays in place.
	blit_row(ren, th, row, t, 0.0, x0, x, y, 255);

	// New characters: fade in, grow and rise into place from below.
	if (x1 > x0) {
		const e = anim::ease_out(v.fx_pop);
		const sw = x1 - x0;
		const sc = 0.7f32 + 0.3f32 * e;
		const dw = sw * sc;
		const dh = row.h * sc;
		const src = frect { x = x0, y = 0.0, w = sw, h = row.h };
		const dst = frect {
			x = x + x0 + (sw - dw) / 2.0f32,
			y = y + (row.h - dh) + (1.0f32 - e) * row.h * 0.2f32,
			w = dw,
			h = dh,
		};
		const nc = kind_color(th, kind_at_x(row, x0));
		sdl_set_texture_color_mod(t, nc.r, nc.g, nc.b);
		sdl_set_texture_alpha_mod(t, (255.0f32 * e): u8);
		sdl_render_texture(ren, t, &src, &dst);
	};

	// The rest of the line: slides to its place.
	blit_row(ren, th, row, t, x1, row.w - x1, x + x1 + v.fx_slide, y, 255);
};

// ---- edit animation ----

// Remembers what changed and starts the animation.
fn register_change(v: *view, ed: *editor::editor, font: *opaque, lh: f32) void = {
	const ch = &ed.last;
	const b = &ed.buf;
	v.seen_serial = ch.serial;
	v.states_n = 0;
	const line = buffer::line_of(b, ch.at);

	if (ch.removed_lines == 0 && ch.inserted_lines == 0) {
		// Edit within a single line: the new characters fade in, the rest
		// of the line shifts by the difference between the removed and inserted widths.
		const ls = buffer::line_start(b, line);
		const x0 = prefix_width(v, font, b, ls, ch.at);
		const x1 = prefix_width(v, font, b, ls, ch.at + ch.inserted_n);
		fill_scratch(v, ch.removed);
		const wr = text_width(font, v.scratch);
		const wi = x1 - x0;
		if (v.fx_on && v.fx_line == line) {
			v.fx_slide += wr - wi;
		} else {
			v.fx_slide = wr - wi;
		};
		v.fx_on = true;
		v.fx_line = line;
		v.fx_x0 = x0;
		v.fx_x1 = x1;
		if (ch.inserted_n > 0) {
			v.fx_pop = 0.0;
		} else {
			v.fx_pop = 1.0;
		};
	} else {
		// Lines were added or removed: the lines below slide smoothly.
		const gap = (ch.removed_lines: f32) - (ch.inserted_lines: f32);
		v.fx_vline = line + 1 + ch.inserted_lines;
		v.fx_vshift += gap * lh;
		const limit = 4.0f32 * lh;
		if (v.fx_vshift > limit) {
			v.fx_vshift = limit;
		};
		if (v.fx_vshift < -limit) {
			v.fx_vshift = -limit;
		};
		v.fx_slide = 0.0;
		v.fx_pop = 1.0;
	};
};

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
