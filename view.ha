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
