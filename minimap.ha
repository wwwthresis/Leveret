// Scrollbar and code minimap on the right edge of an editor pane.

use anim;
use buffer;
use editor;
use syntax;
use theme;

def BAR_W: f32 = 12.0f32;
// The minimap shows this many columns, one pixel each, and two pixels per line.
def MAP_COLS: size = 100;
def MAP_LINE_H: f32 = 2.0f32;
def MAP_PAD: f32 = 6.0f32;
// Panes narrower than this (logical pixels) have no minimap.
def MAP_MIN_PANE: f32 = 560.0f32;
def MAP_BATCH: size = 16000;

// What the pointer is over: the scrollbar or the minimap.
def HIT_NONE: u8 = 0;
def HIT_BAR: u8 = 1;
def HIT_MAP: u8 = 2;

fn map_shown(v: *view, cv: *canvas) bool =
	v.bars && v.map_on && cv.w >= MAP_MIN_PANE * cv.scale;

fn map_w(v: *view, cv: *canvas) f32 = {
	if (!map_shown(v, cv)) {
		return 0.0f32;
	};
	return ((MAP_COLS: f32) + 2.0f32 * MAP_PAD) * cv.scale;
};

// Width taken from the right side of the pane, so the text never runs under it.
fn bars_w(v: *view, cv: *canvas) f32 = {
	if (!v.bars) {
		return 0.0f32;
	};
	return BAR_W * cv.scale + map_w(v, cv);
};

// Lines that fit on the screen, and how far the view can be scrolled (the last line stops at the top).
fn page_lines(cv: *canvas) f32 = cv.h / cv.lh;

fn max_scroll(cv: *canvas, count: size) f32 = {
	const m = ((count - 1): f32) * cv.lh;
	if (m < 1.0f32) {
		return 1.0f32;
	};
	return m;
};

// Rows the scroll range is measured in: the visual ones when lines wrap.
fn scroll_rows(v: *view, count: size) size = {
	if (v.wrapped && len(v.wpre) > 0) {
		return v.wpre[len(v.wpre) - 1];
	};
	return count;
};

// Line (with a fraction) at a visual row, and back; the minimap draws lines, the view scrolls rows.
fn row_to_line_f(v: *view, row: f32) f32 = {
	if (!v.wrapped || len(v.wpre) < 2 || row <= 0.0f32) {
		return row;
	};
	const total = v.wpre[len(v.wpre) - 1];
	if (row >= (total: f32)) {
		return ((len(v.wpre) - 1): f32) + (row - (total: f32));
	};
	const line = vrow_line(v, row: size);
	const n = v.wpre[line + 1] - v.wpre[line];
	return (line: f32) + (row - (v.wpre[line]: f32)) / (n: f32);
};

fn line_to_row_f(v: *view, line: f32) f32 = {
	if (!v.wrapped || len(v.wpre) < 2 || line <= 0.0f32) {
		return line;
	};
	const count = len(v.wpre) - 1;
	if (line >= (count: f32)) {
		return (v.wpre[count]: f32) + (line - (count: f32));
	};
	const l = line: size;
	const n = v.wpre[l + 1] - v.wpre[l];
	return (v.wpre[l]: f32) + (line - (l: f32)) * (n: f32);
};

// ---- geometry ----

// Thumb of the scrollbar: top and height in pixels.
fn thumb(v: *view, cv: *canvas, count: size) (f32, f32) = {
	const total = max_scroll(cv, scroll_rows(v, count)) + cv.h;
	let h = cv.h * cv.h / total;
	const min_h = 24.0f32 * cv.scale;
	if (h < min_h) {
		h = min_h;
	};
	if (h > cv.h) {
		h = cv.h;
	};
	const f = anim::clamp01(v.scroll_y / max_scroll(cv, scroll_rows(v, count)));
	return (cv.oy + f * (cv.h - h), h);
};

// How far the minimap is shifted up: long files scroll along with the view, in proportion.
fn map_offset(v: *view, cv: *canvas, count: size) f32 = {
	const total = (count: f32) * MAP_LINE_H * cv.scale;
	if (total <= cv.h) {
		return 0.0f32;
	};
	return anim::clamp01(v.scroll_y / max_scroll(cv, scroll_rows(v, count))) * (total - cv.h);
};

fn bars_hit(v: *view, cv: *canvas, x: f32, y: f32) u8 = {
	if (!v.bars || y < cv.oy || y >= cv.oy + cv.h) {
		return HIT_NONE;
	};
	const bx = cv.ox + cv.w - BAR_W * cv.scale;
	if (x >= bx && x < cv.ox + cv.w) {
		return HIT_BAR;
	};
	if (map_shown(v, cv) && x >= bx - map_w(v, cv) && x < bx) {
		return HIT_MAP;
	};
	return HIT_NONE;
};

// ---- pointer ----

fn bars_scroll_to(v: *view, cv: *canvas, ed: *editor::editor, which: u8, y: f32, jump: bool) void = {
	const count = buffer::line_count(&ed.buf);
	const top = max_scroll(cv, scroll_rows(v, count));
	let to = 0.0f32;
	if (which == HIT_BAR) {
		const (_, th) = thumb(v, cv, count);
		const room = cv.h - th;
		if (room < 1.0f32) {
			return;
		};
		to = anim::clamp01((y - v.drag_off - cv.oy) / room) * top;
	} else {
		const line = (y - cv.oy + map_offset(v, cv, count)) / (MAP_LINE_H * cv.scale);
		to = (line_to_row_f(v, line) - page_lines(cv) / 2.0f32) * cv.lh;
		if (to < 0.0f32) {
			to = 0.0f32;
		};
		if (to > top) {
			to = top;
		};
	};
	v.target_y = to;
	// following the pointer: no spring between the hand and the picture
	if (!jump) {
		v.scroll_y = to;
		v.vel_y = 0.0f32;
	};
};

// A press on the scrollbar or the minimap; false when it is somewhere else.
fn bars_down(v: *view, cv: *canvas, ed: *editor::editor, x: f32, y: f32) bool = {
	const which = bars_hit(v, cv, x, y);
	if (which == HIT_NONE) {
		return false;
	};
	v.drag = which;
	if (which == HIT_BAR) {
		const (ty, th) = thumb(v, cv, buffer::line_count(&ed.buf));
		// grabbing the thumb keeps the spot under the pointer; a click elsewhere centers it
		v.drag_off = if (y >= ty && y < ty + th) y - ty else th / 2.0f32;
		bars_scroll_to(v, cv, ed, which, y, !(y >= ty && y < ty + th));
	} else {
		bars_scroll_to(v, cv, ed, which, y, true);
	};
	return true;
};

fn bars_move(v: *view, cv: *canvas, ed: *editor::editor, y: f32) void = {
	if (v.drag != HIT_NONE) {
		bars_scroll_to(v, cv, ed, v.drag, y, false);
	};
};

// ---- drawing ----

fn map_flush(v: *view, ren: *opaque) void = {
	if (len(v.mm_idx) == 0) {
		return;
	};
	sdl_render_geometry(ren, null, &v.mm_verts[0], len(v.mm_verts): int, &v.mm_idx[0], len(v.mm_idx): int);
	delete(v.mm_verts[..]);
	delete(v.mm_idx[..]);
};

fn map_quad(v: *view, ren: *opaque, x: f32, y: f32, w: f32, h: f32, col: theme::rgb, a: f32) void = {
	const base = len(v.mm_verts): int;
	const r = (col.r: f32) / 255.0f32;
	const g = (col.g: f32) / 255.0f32;
	const b = (col.b: f32) / 255.0f32;
	const xs: [4]f32 = [x, x + w, x + w, x];
	const ys: [4]f32 = [y, y, y + h, y + h];
	for (let i = 0z; i < 4; i += 1) {
		append(v.mm_verts, vertex {
			x = xs[i], y = ys[i], r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32,
		})!;
	};
	const idx: [6]int = [base, base + 1, base + 2, base, base + 2, base + 3];
	append(v.mm_idx, idx...)!;
	if (len(v.mm_verts) >= MAP_BATCH) {
		map_flush(v, ren);
	};
};

// One line of code as colored dashes, one per run of characters of the same kind.
fn map_line(v: *view, ren: *opaque, th: *theme::theme, b: *buffer::buffer, line: size, x0: f32, y: f32, s: f32) void = {
	const ls = buffer::line_start(b, line);
	const le = cap_end(b, ls, buffer::line_end(b, line), MAP_COLS * 4);
	delete(v.mm_raw[..]);
	buffer::slice_into(b, ls, le, &v.mm_raw);
	const src = v.mm_raw;
	const st = line_state(v, b, line);
	syntax::highlight_line(v.lang, st, src, &v.mm_tmp);

	const h = if (s * MAP_LINE_H * 0.6f32 < 1.0f32) 1.0f32 else s * MAP_LINE_H * 0.6f32;
	let sp = 0z;
	let col = 0z;
	let from = 0z;
	let to = 0z;
	let open = false;
	let kind = 0u8;
	for (let i = 0z; i < len(src); i += 1) {
		const c = src[i];
		if (c & 0xc0 == 0x80) {
			continue;
		};
		for (sp < len(v.mm_tmp) && v.mm_tmp[sp].end <= i) {
			sp += 1;
		};
		let k = 0u8;
		if (sp < len(v.mm_tmp) && v.mm_tmp[sp].start <= i) {
			k = v.mm_tmp[sp].kind: u8;
		};
		const w = if (c == 9) tab_width - col % tab_width else 1z;
		if (c == ' ' || c == 9 || c == 13) {
			if (open) {
				const cc = if (kind == 0) th.fg else kind_color(th, kind);
				map_quad(v, ren, x0 + (from: f32) * s, y, ((to - from): f32) * s, h, cc, if (kind == 0) 0.55f32 else 0.9f32);
				open = false;
			};
		} else if (open && kind == k && to == col) {
			to = col + w;
		} else {
			if (open) {
				const cc = if (kind == 0) th.fg else kind_color(th, kind);
				map_quad(v, ren, x0 + (from: f32) * s, y, ((to - from): f32) * s, h, cc, if (kind == 0) 0.55f32 else 0.9f32);
			};
			open = true;
			kind = k;
			from = col;
			to = col + w;
		};
		col += w;
		if (col >= MAP_COLS) {
			break;
		};
	};
	if (open) {
		const cc = if (kind == 0) th.fg else kind_color(th, kind);
		map_quad(v, ren, x0 + (from: f32) * s, y, ((to - from): f32) * s, h, cc, if (kind == 0) 0.55f32 else 0.9f32);
	};
};

fn draw_bars(v: *view, cv: *canvas, ed: *editor::editor, th: *theme::theme, cur_line: size) void = {
	if (!v.bars) {
		return;
	};
	const ren = cv.ren;
	const s = cv.scale;
	const b = &ed.buf;
	const count = buffer::line_count(b);
	const bx = cv.ox + cv.w - BAR_W * s;

	if (map_shown(v, cv)) {
		const mw = map_w(v, cv);
		const mx = bx - mw;
		fill(ren, mx, cv.oy, mw, cv.h, th.bg, 0.35f32);
		fill(ren, mx, cv.oy, 1.0f32, cv.h, th.fg, 0.06f32);
		const clip = irect { x = mx: int, y = cv.oy: int, w = mw: int, h = cv.h: int };
		sdl_set_render_clip_rect(ren, &clip);

		const lh = MAP_LINE_H * s;
		const off = map_offset(v, cv, count);
		const first = (off / lh): size;
		let last = first + (cv.h / lh): size + 1;
		if (last > count - 1) {
			last = count - 1;
		};

		// the part of the file on the screen
		const top_row = v.scroll_y / cv.lh;
		const top_line = row_to_line_f(v, top_row);
		const sy = cv.oy + top_line * lh - off;
		const sh = (row_to_line_f(v, top_row + page_lines(cv)) - top_line) * lh;
		const lit = if (v.drag == HIT_MAP) 0.16f32 else if (v.hot == HIT_MAP) 0.11f32 else 0.07f32;
		fill(ren, mx, sy, mw, sh, th.fg, lit);

		// git changes along the right edge
		for (let c .. v.changes) {
			const y = cv.oy + (c.first: f32) * lh - off;
			let h = (c.count: f32) * lh;
			if (h < 2.0f32 * s) {
				h = 2.0f32 * s;
			};
			fill(ren, bx - 3.0f32 * s, y, 2.0f32 * s, h, change_color(c.kind), if (c.staged) 0.5f32 else 0.9f32);
		};

		const x0 = mx + MAP_PAD * s;
		for (let line = first; line <= last; line += 1) {
			map_line(v, ren, th, b, line, x0, cv.oy + (line: f32) * lh - off, s);
		};
		map_flush(v, ren);

		// the cursor line
		const cy = cv.oy + (cur_line: f32) * lh - off;
		fill(ren, mx, cy, mw, lh, th.accent, 0.55f32);
		sdl_set_render_clip_rect(ren, null);
	};

	// scrollbar
	const (ty, tl) = thumb(v, cv, count);
	const grab = v.drag == HIT_BAR;
	const w = if (grab || v.hot == HIT_BAR) 8.0f32 * s else 5.0f32 * s;
	const k = if (grab) 0.45f32 else if (v.hot == HIT_BAR) 0.32f32 else 0.2f32;
	fill(ren, bx, cv.oy, BAR_W * s, cv.h, th.bg, 0.2f32);
	fill(ren, bx + BAR_W * s - w - 2.0f32 * s, ty, w, tl, th.fg, k);
};
