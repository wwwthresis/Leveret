// Editor rendering and all animations.

use anim;
use buffer;
use bytes;
use editor;
use search;
use strings;
use syntax;
use theme;
use types::c;
use wrap;

def MARGIN_X: f32 = 40.0;
def MARGIN_Y: f32 = 40.0;
def CARET_W: f32 = 2.0;
// When displayed, a tab is replaced with this many spaces.
// Columns per tab stop; the config file can change it.
let tab_width: size = 4;

// Animation speeds (1/s) and durations (s).
def SCROLL_OMEGA: f32 = 13.0;
def SCROLL_X_OMEGA: f32 = 16.0;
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
	// Graph only: the frame the row was last drawn in.
	stamp: size,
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

// A diagnostic range in buffer bytes (the language server's, mapped by lspui).
type mark = struct {
	from: size,
	to: size,
	// 1 error, 2 warning, 3 info, 4 hint
	sev: u8,
};

// A changed block against git's HEAD, in buffer lines (gitui fills these in).
type vchange = struct {
	first: size,
	// 0 for a deletion: the mark then sits on the top edge of `first`
	count: size,
	// 0 added, 1 modified, 2 deleted
	kind: u8,
	// the block is already in the index
	staged: bool,
};

fn change_color(kind: u8) theme::rgb = switch (kind) {
case 0 => yield theme::rgb { r = 0x7f, g = 0xc8, b = 0x8f };
case 1 => yield theme::rgb { r = 0xe5, g = 0xc0, b = 0x7b };
case => yield theme::rgb { r = 0xe0, g = 0x6c, b = 0x75 };
};

fn sev_color(sev: u8) theme::rgb = switch (sev) {
case 1 => yield theme::rgb { r = 0xe0, g = 0x6c, b = 0x75 };
case 2 => yield theme::rgb { r = 0xe5, g = 0xc0, b = 0x7b };
case 3 => yield theme::rgb { r = 0x61, g = 0xaf, b = 0xef };
case => yield theme::rgb { r = 0x9a, g = 0xa5, b = 0xb1 };
};

type view = struct {
	marks: []mark,
	changes: []vchange,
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
	// The lexer ran out of its time slice before reaching the visible lines.
	lex_short: bool,
	tmp: []syntax::span,

	// Text being searched for (matches are highlighted) and a copy of the current line.
	find_query: []u8,
	fline: []u8,

	// Scroll in pixels (world coordinates) and its target.
	scroll_x: f32,
	scroll_y: f32,
	target_x: f32,
	target_y: f32,
	// The main editor has a scrollbar (bars) and maybe a minimap; hot and drag: what the pointer
	// is over and what it holds.
	bars: bool,
	map_on: bool,
	hot: u8,
	drag: u8,
	drag_off: f32,
	mm_raw: []u8,
	mm_tmp: []syntax::span,
	mm_verts: []vertex,
	mm_idx: []int,
	// Scroll speeds (px/s) for the springs.
	vel_x: f32,
	vel_y: f32,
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

	// Margins around the text (the main editor uses MARGIN_X/MARGIN_Y, graph cards use small ones).
	pad_x: f32,
	pad_y: f32,

	// Line number digits '0'..'9' as white textures (colored at draw time) and their size.
	digits: [10]nullable *opaque,
	digit_w: f32,
	digit_h: f32,

	mascot: nullable *opaque,
	// Mascot height relative to its width.
	mascot_aspect: f32,
	// 0 means the mascot is in the corner, 1 means centered in the empty window.
	mascot_k: f32,

	// Soft wrap. cfg: 0 auto (prose files), 1 on, 2 off; user is the Alt+Z choice for this file.
	wrap_cfg: u8,
	wrap_user: u8,
	wrap_prose: bool,
	// In effect as of the last frame. wpre[line] is the first visual row of a line, wpre[count]
	// the total.
	wrapped: bool,
	wpre: []size,
	wcols: size,
	wserial: u64,
	wlen: size,
	wvalid: bool,
	wtmp: []u8,
	wrel: []size,
	wseg: []size,
	// Column kept by Up/Down, valid while the cursor is where the last move left it.
	want_x: f32,
	want_cur: size,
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
		marks = [],
		changes = [],
		rows = [],
		raw = [],
		scratch = [],
		verts = [],
		lang = syntax::plain(),
		states = [],
		states_n = 0,
		lex_short = false,
		tmp = [],
		find_query = [],
		fline = [],
		scroll_x = 0.0,
		scroll_y = 0.0,
		target_x = 0.0,
		target_y = 0.0,
		vel_x = 0.0,
		vel_y = 0.0,
		bars = false,
		map_on = true,
		hot = 0,
		drag = 0,
		drag_off = 0.0,
		mm_raw = [],
		mm_tmp = [],
		mm_verts = [],
		mm_idx = [],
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
		pad_x = MARGIN_X,
		pad_y = MARGIN_Y,
		digits = [null...],
		digit_w = 0.0,
		digit_h = 0.0,
		mascot = null,
		mascot_aspect = 1.0,
		mascot_k = 0.0,
		wrap_cfg = 0,
		wrap_user = 0,
		wrap_prose = false,
		wrapped = false,
		wpre = [],
		wcols = 0,
		wserial = 0,
		wlen = 0,
		wvalid = false,
		wtmp = [],
		wrel = [],
		wseg = [],
		want_x = 0.0,
		want_cur = 0,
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
	free(v.marks);
	free(v.changes);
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
	free(v.mm_raw);
	free(v.mm_tmp);
	free(v.mm_verts);
	free(v.mm_idx);
	free(v.states);
	free(v.tmp);
	free(v.find_query);
	free(v.fline);
	free(v.wpre);
	free(v.wtmp);
	free(v.wrel);
	free(v.wseg);
	free(v.caret);
	free(v.caret_rate);
	free(v.caret_alpha);
};

fn visible_rows(cv: *canvas, pad_y: f32) size = {
	const avail = cv.h - 2.0f32 * pad_y * cv.scale;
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
			stamp = 0,
		})!;
	};
};

// ---- text ----

// Prepares text for display: tabs jump to the next tab stop, a trailing '\r' (CRLF) is dropped.
fn fill_scratch(v: *view, src: []u8) void = {
	delete(v.scratch[..]);
	let n = len(src);
	if (n > 0 && src[n - 1] == 13) {
		n -= 1;
	};
	let col = 0z;
	for (let i = 0z; i < n; i += 1) {
		if (src[i] == 9) {
			const stop = tab_width - col % tab_width;
			for (let k = 0z; k < stop; k += 1) {
				append(v.scratch, 32u8)!;
			};
			col += stop;
		} else {
			append(v.scratch, src[i])!;
			// continuation bytes don't start a new column
			if (src[i] & 0xc0 != 0x80) {
				col += 1;
			};
		};
	};
};

// Text width in pixels.
// SDL_ttf 3.2 drops the second half of a flag that ends a string, a trailing space brings it back.
fn ends_in_flag(s: []u8) bool = {
	const n = len(s);
	return n >= 4 && s[n - 4] == 0xf0 && s[n - 3] == 0x9f && s[n - 2] == 0x87 && s[n - 1] >= 0xa6;
};

fn raw_width(font: *opaque, s: []u8) f32 = {
	let w: int = 0;
	let h: int = 0;
	if (!ttf_get_string_size(font, &s[0]: *const c::char, len(s), &w, &h)) {
		return 0.0;
	};
	return w: f32;
};

fn text_width(font: *opaque, s: []u8) f32 = {
	if (len(s) == 0) {
		return 0.0;
	};
	if (!ends_in_flag(s)) {
		return raw_width(font, s);
	};
	let padded: []u8 = [];
	defer free(padded);
	append(padded, s...)!;
	append(padded, ' ')!;
	const space: [1]u8 = [' '];
	return raw_width(font, padded) - raw_width(font, space);
};

// Past this many bytes a line is shown cut off: a minified file with one 20 MB line would
// otherwise mean a texture and a lexer pass over all of it, on every frame.
def LINE_CAP: size = 4000;

// `end` of a line starting at `from`, pulled back to LINE_CAP bytes (on a character boundary).
fn cap_end(b: *buffer::buffer, from: size, end: size, cap: size) size = {
	if (end - from <= cap) {
		return end;
	};
	let e = from + cap;
	for (e > from && (buffer::byte_at(b, e) & 0xC0) == 0x80) {
		e -= 1;
	};
	return e;
};

// Files that read as text rather than code.
fn is_prose(path: str) bool = {
	if (len(path) == 0) {
		return true;
	};
	const base = match (strings::rindex(path, '/')) {
	case let i: size =>
		yield strings::fromutf8_unsafe(strings::toutf8(path)[i + 1..]);
	case void =>
		yield path;
	};
	const ext = match (strings::rindex(base, '.')) {
	case let i: size =>
		yield strings::fromutf8_unsafe(strings::toutf8(base)[i + 1..]);
	case void =>
		// README, LICENSE and friends
		for (let c .. strings::toutf8(base)) {
			if (c >= 'a' && c <= 'z') {
				return false;
			};
		};
		return len(base) > 0;
	};
	return ext == "md" || ext == "markdown" || ext == "txt" || ext == "rst" || ext == "adoc" || ext == "org";
};

def WRAP_MAX: size = 1024 * 1024;

fn wrap_wanted(v: *view) bool = {
	if (v.wrap_user != 0) {
		return v.wrap_user == 1;
	};
	if (v.wrap_cfg != 0) {
		return v.wrap_cfg == 1;
	};
	return v.wrap_prose;
};

// Alt+Z; returns the new state.
fn view_wrap_toggle(v: *view) bool = {
	const now = !wrap_wanted(v);
	v.wrap_user = if (now) 1 else 2;
	v.wvalid = false;
	return now;
};

// Brings the row table up to date. False when this view does not wrap.
fn wrap_sync(v: *view, cv: *canvas, ed: *editor::editor) bool = {
	const b = &ed.buf;
	if (!v.bars || !wrap_wanted(v) || b.length > WRAP_MAX) {
		v.wrapped = false;
		return false;
	};
	const count = buffer::line_count(b);
	const avail = cv.w - bars_w(v, cv) - left_pad(cv, count) - v.pad_x * cv.scale;
	const zero: [1]u8 = [48];
	const cw = text_width(cv.font, zero[..]);
	let cols = 8z;
	if (cw > 0.0f32 && avail > cw * 8.0f32) {
		cols = (avail / cw): size;
	};
	if (v.wvalid && v.wcols == cols && v.wserial == ed.last.serial && v.wlen == b.length
			&& len(v.wpre) == count + 1) {
		v.wrapped = true;
		return true;
	};
	delete(v.wpre[..]);
	let total = 0z;
	for (let line = 0z; line < count; line += 1) {
		append(v.wpre, total)!;
		const ls = buffer::line_start(b, line);
		const le = cap_end(b, ls, buffer::line_end(b, line), LINE_CAP);
		delete(v.wtmp[..]);
		buffer::slice_into(b, ls, le, &v.wtmp);
		total += wrap::rows(v.wtmp, cols, tab_width, null);
	};
	append(v.wpre, total)!;
	v.wcols = cols;
	v.wserial = ed.last.serial;
	v.wlen = b.length;
	v.wvalid = true;
	v.wrapped = true;
	return true;
};

// Fills v.wseg with where the rows of a line start (the first is the line start) and returns the
// end of the line's text.
fn line_segs(v: *view, b: *buffer::buffer, line: size) size = {
	const ls = buffer::line_start(b, line);
	const le = cap_end(b, ls, buffer::line_end(b, line), LINE_CAP);
	delete(v.wseg[..]);
	append(v.wseg, ls)!;
	if (v.wrapped) {
		delete(v.wtmp[..]);
		buffer::slice_into(b, ls, le, &v.wtmp);
		delete(v.wrel[..]);
		wrap::rows(v.wtmp, v.wcols, tab_width, &v.wrel);
		for (let r .. v.wrel) {
			append(v.wseg, ls + r)!;
		};
	};
	return le;
};

// The line that owns a visual row.
fn vrow_line(v: *view, row: size) size = {
	if (len(v.wpre) < 2) {
		return 0;
	};
	let lo = 0z;
	let hi = len(v.wpre) - 1;
	for (hi - lo > 1) {
		const mid = (lo + hi) / 2;
		if (v.wpre[mid] <= row) {
			lo = mid;
		} else {
			hi = mid;
		};
	};
	return lo;
};

// First visual row of a line.
fn row_of(v: *view, line: size) size = {
	if (v.wrapped && line < len(v.wpre)) {
		return v.wpre[line];
	};
	return line;
};

// Visual rows in the whole text.
fn total_rows(v: *view, b: *buffer::buffer) size = {
	if (v.wrapped && len(v.wpre) > 0) {
		return v.wpre[len(v.wpre) - 1];
	};
	return buffer::line_count(b);
};

// Index of the row of a line that holds byte offset pos (after line_segs).
fn seg_of(v: *view, pos: size) size = {
	let k = 0z;
	for (k + 1 < len(v.wseg) && v.wseg[k + 1] <= pos) {
		k += 1;
	};
	return k;
};

fn prefix_width(v: *view, font: *opaque, b: *buffer::buffer, from: size, to_raw: size) f32 = {
	const to = cap_end(b, from, to_raw, LINE_CAP);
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
	let text: []u8 = src;
	let padded: []u8 = [];
	defer free(padded);
	if (ends_in_flag(src)) {
		append(padded, src...)!;
		append(padded, ' ')!;
		text = padded;
	};
	match (ttf_render_text_blended(font, &text[0]: *const c::char, len(text), white)) {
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
	sx: f32,
	sw: f32,
	plain: bool,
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
			blit_row(ren, th, row, t, sx, sw, x + sx, y + off, a: u8);
		};
		return;
	};

	const animated = !plain && v.fx_on && line == v.fx_line
		&& (v.fx_pop < 1.0f32 || anim::absf(v.fx_slide) > 0.05f32);
	if (!animated) {
		blit_row(ren, th, row, t, sx, sw, x + sx, y, 255);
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
	const line = buffer::line_of(b, ch.at);
	// the state at the start of a line only depends on the lines above it
	if (v.states_n > line + 1) {
		v.states_n = line + 1;
	};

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

// ---- scrolling ----

// Moves the scroll target so the cursor stays visible (with a margin of two lines).
fn gutter_w(cv: *canvas, count: size) f32 = {
	let digits = 3z;
	let n = count / 1000;
	for (n > 0) {
		digits += 1;
		n /= 10;
	};
	const zero: [1]u8 = [48];
	return (digits: f32) * text_width(cv.font, zero[..]) + 28.0f32 * cv.scale;
};

// The git bar of a line: a strip at the right edge of the gutter, hollow when staged.
// A deletion is a small triangle on the border between two lines.
fn draw_change_bar(v: *view, ren: *opaque, cv: *canvas, th: *theme::theme, line: size, gw: f32, ry: f32, lh: f32) void = {
	const s = cv.scale;
	for (let c .. v.changes) {
		const col = change_color(c.kind);
		const a = if (c.staged) 0.5f32 else 1.0f32;
		if (c.kind == 2) {
			if (c.first != line) {
				continue;
			};
			for (let i = 0z; i < 3; i += 1) {
				const w = (6.0f32 - 2.0f32 * (i: f32)) * s;
				fill(ren, cv.ox + gw - 7.0f32 * s - 1.0f32 * s, ry - 3.0f32 * s + (i: f32) * 2.0f32 * s, w, 2.0f32 * s, col, a);
			};
			continue;
		};
		if (line < c.first || line >= c.first + c.count) {
			continue;
		};
		if (c.staged) {
			// outline only, so a staged block reads as "handled"
			fill(ren, cv.ox + gw - 7.0f32 * s, ry, 3.0f32 * s, lh, col, 0.22f32);
			fill(ren, cv.ox + gw - 7.0f32 * s, ry, 1.0f32 * s, lh, col, 0.8f32);
		} else {
			fill(ren, cv.ox + gw - 7.0f32 * s, ry, 3.0f32 * s, lh, col, 1.0f32);
		};
		return;
	};
};

// Top of a line on screen (the same math the frame uses).
fn line_top(v: *view, cv: *canvas, line: size) f32 =
	cv.oy + v.pad_y * cv.scale + (row_of(v, line): f32) * cv.lh - v.scroll_y;

// Rows a line takes on screen.
fn line_rows(v: *view, line: size) size = {
	if (v.wrapped && line + 1 < len(v.wpre)) {
		return v.wpre[line + 1] - v.wpre[line];
	};
	return 1;
};

// Where the text of a line ends on screen, for things drawn after it.
fn line_end_x(v: *view, cv: *canvas, b: *buffer::buffer, line: size) f32 = {
	const ls = buffer::line_start(b, line);
	let w = prefix_width(v, cv.font, b, ls, buffer::line_end(b, line));
	if (v.wrapped) {
		line_segs(v, b, line);
		w -= prefix_width(v, cv.font, b, ls, v.wseg[len(v.wseg) - 1]);
	};
	return cv.ox + gutter_w(cv, buffer::line_count(b)) + 10.0f32 * cv.scale + w - v.scroll_x;
};

fn left_pad(cv: *canvas, count: size) f32 = gutter_w(cv, count) + 10.0f32 * cv.scale;

// Creates the digit textures if they are missing (after a font change).
fn ensure_digits(v: *view, ren: *opaque, font: *opaque) void = {
	match (v.digits[0]) {
	case *opaque =>
		return;
	case null => void;
	};
	const white = color { r = 255, g = 255, b = 255, a = 255 };
	for (let i = 0z; i < 10; i += 1) {
		const ch: [1]u8 = [48 + i: u8];
		match (ttf_render_text_blended(font, &ch[0]: *const c::char, 1, white)) {
		case let sf: *opaque =>
			v.digits[i] = sdl_create_texture_from_surface(ren, sf);
			sdl_destroy_surface(sf);
		case null => void;
		};
		match (v.digits[i]) {
		case let t: *opaque =>
			sdl_get_texture_size(t, &v.digit_w, &v.digit_h);
		case null => void;
		};
	};
};

// Draws the number n right-aligned so that it ends at x_right; y is the top of the row.
fn draw_number(v: *view, ren: *opaque, n: size, x_right: f32, y: f32, lh: f32, col: theme::rgb, alpha: u8) void = {
	let digs: [20]u8 = [0...];
	let k = 0z;
	let m = n;
	for (true) {
		digs[k] = (m % 10): u8;
		k += 1;
		m /= 10;
		if (m == 0) {
			break;
		};
	};
	const dy = y + (lh - v.digit_h) / 2.0f32;
	for (let i = 0z; i < k; i += 1) {
		const d = digs[k - 1 - i];
		match (v.digits[d: size]) {
		case let t: *opaque =>
			const x = x_right - ((k - i): f32) * v.digit_w;
			const dst = frect { x = x, y = dy, w = v.digit_w, h = v.digit_h };
			sdl_set_texture_color_mod(t, col.r, col.g, col.b);
			sdl_set_texture_alpha_mod(t, alpha);
			sdl_render_texture(ren, t, null, &dst);
		case null => void;
		};
	};
};

fn follow(v: *view, cv: *canvas, cx: f32, cy: f32, rows: size, left: f32) void = {
	const lh = cv.lh;
	let off = 0.0f32;
	if (rows >= 7) {
		off = 2.0f32 * lh;
	};
	const view_h = (rows: f32) * lh;
	if (cy < v.target_y + off) {
		v.target_y = cy - off;
	} else if (cy + lh + off > v.target_y + view_h) {
		v.target_y = cy + lh + off - view_h;
	};

	const view_w = cv.w - bars_w(v, cv) - left - v.pad_x * cv.scale;
	const so = 3.0f32 * lh;
	if (cx < v.target_x + so) {
		v.target_x = cx - so;
	} else if (cx + so > v.target_x + view_w) {
		v.target_x = cx + so - view_w;
	};
};

fn view_wheel(v: *view, dx: f32, dy: f32, lh: f32) void = {
	v.target_y -= dy * 3.0f32 * lh;
	v.target_x -= dx * 3.0f32 * lh;
};

// ---- cursor ----

// New cursor target: the corners are assigned speeds based on the direction of movement.
fn retarget(v: *view, gx: f32, gy: f32, w: f32, h: f32) void = {
	if (!v.have_goal) {
		// First frame: put the corners in place immediately, so there is no trail from the window corner.
		for (let i = 0z; i < 4; i += 1) {
			v.caret[i] = point {
				x = gx + CORNER_U[i] * w,
				y = gy + CORNER_V[i] * h,
			};
		};
		v.have_goal = true;
	} else {
		const dx = gx - v.goal.x;
		const dy = gy - v.goal.y;
		for (let i = 0z; i < 4; i += 1) {
			v.caret_rate[i] = anim::corner_rate(CORNER_U[i], CORNER_V[i], dx, dy);
		};
	};
	v.goal = point { x = gx, y = gy };
};

// One step of the corners moving toward the target, and recomputing the trail opacity.
fn step_caret(v: *view, w: f32, h: f32, dt: f32) void = {
	for (let i = 0z; i < 4; i += 1) {
		const tx = v.goal.x + CORNER_U[i] * w;
		const ty = v.goal.y + CORNER_V[i] * h;
		v.caret[i].x = anim::approach(v.caret[i].x, tx, v.caret_rate[i], dt, 0.05f32);
		v.caret[i].y = anim::approach(v.caret[i].y, ty, v.caret_rate[i], dt, 0.05f32);
		const dist = anim::absf(tx - v.caret[i].x) + anim::absf(ty - v.caret[i].y);
		v.caret_alpha[i] = anim::trail_alpha(dist, 3.0f32 * h);
	};
};

// Draws the cursor quadrilateral. grow spreads the corners out from the center (glow), alpha is
// multiplied by each corner's opacity, so the tail of the trail is paler.
fn draw_caret(
	v: *view,
	ren: *opaque,
	ox: f32,
	oy: f32,
	col: theme::rgb,
	alpha: f32,
	grow: f32,
) void = {
	let cx = 0.0f32;
	let cy = 0.0f32;
	for (let i = 0z; i < 4; i += 1) {
		cx += v.caret[i].x;
		cy += v.caret[i].y;
	};
	cx /= 4.0f32;
	cy /= 4.0f32;

	delete(v.verts[..]);
	for (let i = 0z; i < 4; i += 1) {
		let px = v.caret[i].x;
		let py = v.caret[i].y;
		if (px < cx) {
			px -= grow;
		} else {
			px += grow;
		};
		if (py < cy) {
			py -= grow;
		} else {
			py += grow;
		};
		append(v.verts, vertex {
			x = px + ox,
			y = py + oy,
			r = (col.r: f32) / 255.0f32,
			g = (col.g: f32) / 255.0f32,
			b = (col.b: f32) / 255.0f32,
			a = alpha * v.caret_alpha[i],
			tu = 0.0,
			tv = 0.0,
		})!;
	};
	const idx: [6]int = [0, 1, 2, 0, 2, 3];
	sdl_render_geometry(ren, null, &v.verts[0], 4, &idx[0], 6);
};

// ---- mascot ----

// The mascot sits behind the text.
fn draw_mascot(v: *view, cv: *canvas, th: *theme::theme) void = {
	match (v.mascot) {
	case let t: *opaque =>
		const k = anim::smooth(v.mascot_k);
		const small = 140.0f32 * cv.scale;
		const big = 260.0f32 * cv.scale;
		const msize = small + (big - small) * k;
		const corner_x = cv.ox + cv.w - bars_w(v, cv) - small / 2.0f32 - 28.0f32 * cv.scale;
		const corner_y = cv.oy + cv.h - small / 2.0f32 - 22.0f32 * cv.scale;
		const x = corner_x + (cv.ox + cv.w / 2.0f32 - corner_x) * k;
		const y = corner_y + (cv.oy + cv.h / 2.0f32 - corner_y) * k;
		const alpha = 0.10f32 + (0.42f32 - 0.10f32) * k;
		sdl_set_texture_color_mod(t, th.accent.r, th.accent.g, th.accent.b);
		sdl_set_texture_alpha_mod(t, (alpha * 255.0f32): u8);
		const dst = frect {
			x = x - msize / 2.0f32,
			y = y - msize * v.mascot_aspect / 2.0f32,
			w = msize,
			h = msize * v.mascot_aspect,
		};
		sdl_render_texture(cv.ren, t, null, &dst);
	case null => void;
	};
};

// Color adjusted for opacity for Wayland: the window buffer stores premultiplied alpha.
fn premul(c: u8, a: u8) u8 = ((c: u32) * (a: u32) / 255): u8;

// ---- frame ----

def LEX_SLICE_NS: u64 = 6000000;

// Lines are lexed only this far; what follows on a longer line is guessed.
def LEX_CAP: size = 20000;

// Lexer state at the start of `line` (block comments and multi-line strings carry over from the
// lines above).
fn line_state(v: *view, b: *buffer::buffer, line: size) u8 = {
	if (v.lang == syntax::plain()) {
		return 0;
	};
	if (v.states_n == 0) {
		delete(v.states[..]);
		append(v.states, syntax::NORMAL)!;
		v.states_n = 1;
	};
	// A jump into a huge file would lex everything above it in one frame. Work in slices
	// instead: the lines meanwhile are drawn as plain code and fix themselves once the
	// lexer has caught up.
	if (v.lex_short && v.states_n <= line) {
		return syntax::NORMAL;
	};
	const t0 = sdl_get_ticks_ns();
	for (v.states_n <= line) {
		const i = v.states_n - 1;
		delete(v.raw[..]);
		const lsi = buffer::line_start(b, i);
		buffer::slice_into(b, lsi, cap_end(b, lsi, buffer::line_end(b, i), LEX_CAP), &v.raw);
		fill_scratch(v, v.raw);
		const next = syntax::highlight_line(v.lang, v.states[i], v.scratch, &v.tmp);
		append(v.states, next)!;
		v.states_n += 1;
		if (v.states_n % 256 == 0 && sdl_get_ticks_ns() - t0 > LEX_SLICE_NS) {
			break;
		};
	};
	if (v.states_n <= line) {
		v.lex_short = true;
		return syntax::NORMAL;
	};
	return v.states[line];
};

fn view_set_find(v: *view, q: []u8) void = {
	if (bytes::equal(v.find_query, q)) {
		return;
	};
	delete(v.find_query[..]);
	append(v.find_query, q...)!;
};

// Byte offset in the text under pixel (px, py), for mouse clicks. cv is the editor canvas of the
// last frame.
fn view_hit(v: *view, cv: *canvas, ed: *editor::editor, px: f32, py: f32) size = {
	const b = &ed.buf;
	const wrapped = wrap_sync(v, cv, ed);
	const mx = cv.ox + left_pad(cv, buffer::line_count(b));
	const my = cv.oy + v.pad_y * cv.scale;
	let fl = (py - my + v.scroll_y) / cv.lh;
	if (fl < 0.0f32) {
		fl = 0.0f32;
	};
	let row = fl: size;
	const rows = total_rows(v, b);
	if (row >= rows) {
		row = rows - 1;
	};
	let line = row;
	let k = 0z;
	if (wrapped) {
		line = vrow_line(v, row);
		k = row - v.wpre[line];
	};
	const ls = buffer::line_start(b, line);
	let le = line_segs(v, b, line);
	if (le > ls && buffer::byte_at(b, le - 1) == 13) {
		le -= 1;
	};
	const sa = v.wseg[k];
	const last_seg = k + 1 >= len(v.wseg);
	const sz = if (last_seg) le else v.wseg[k + 1];
	const base = if (wrapped) prefix_width(v, cv.font, b, ls, sa) else 0.0f32;
	const x = px - mx + v.scroll_x + base;
	let pos = sa;
	let prev = base;
	for (pos < sz) {
		const nxt = buffer::next_cluster(b, pos);
		const w = prefix_width(v, cv.font, b, ls, nxt);
		if (x < (prev + w) / 2.0f32) {
			return pos;
		};
		prev = w;
		pos = nxt;
	};
	// past the end of a soft row: stay on it, the next offset belongs to the row below
	if (!last_seg && sz > sa) {
		return buffer::prev_cluster(b, sz);
	};
	return sz;
};

// Up and Down by visual rows; false when the view does not wrap (the editor moves by lines then).
fn view_move_rows(v: *view, cv: *canvas, ed: *editor::editor, dir: int, extend: bool) bool = {
	if (!wrap_sync(v, cv, ed)) {
		return false;
	};
	const b = &ed.buf;
	const line = buffer::line_of(b, ed.cur);
	const ls = buffer::line_start(b, line);
	line_segs(v, b, line);
	const k = seg_of(v, ed.cur);
	const row = v.wpre[line] + k;
	const rows = total_rows(v, b);
	if ((dir < 0 && row == 0) || (dir > 0 && row + 1 >= rows)) {
		return true;
	};
	if (ed.cur != v.want_cur) {
		v.want_x = prefix_width(v, cv.font, b, ls, ed.cur) - prefix_width(v, cv.font, b, ls, v.wseg[k]);
	};
	const to = if (dir < 0) row - 1 else row + 1;
	const tl = vrow_line(v, to);
	const tk = to - v.wpre[tl];
	const tls = buffer::line_start(b, tl);
	let tle = line_segs(v, b, tl);
	if (tle > tls && buffer::byte_at(b, tle - 1) == 13) {
		tle -= 1;
	};
	const sa = v.wseg[tk];
	const last_seg = tk + 1 >= len(v.wseg);
	const sz = if (last_seg) tle else v.wseg[tk + 1];
	const base = prefix_width(v, cv.font, b, tls, sa);
	let pos = sa;
	let prev = base;
	let found = false;
	for (pos < sz) {
		const nxt = buffer::next_cluster(b, pos);
		const w = prefix_width(v, cv.font, b, tls, nxt);
		if (base + v.want_x < (prev + w) / 2.0f32) {
			found = true;
			break;
		};
		prev = w;
		pos = nxt;
	};
	if (!found && !last_seg && sz > sa) {
		pos = buffer::prev_cluster(b, sz);
	};
	editor::set_cursor(ed, pos, extend);
	v.want_cur = ed.cur;
	return true;
};

fn view_set_lang(v: *view, path: str) void = {
	v.lang = syntax::detect(path);
	v.wrap_prose = is_prose(path);
	v.wrap_user = 0;
	v.wvalid = false;
	v.states_n = 0;
	view_invalidate(v);
};

// Updates all animations and draws the frame. now_ns is the time in nanoseconds, idle_ms is how
// many ms have passed since the last input (blinking depends on it).
fn view_frame(
	v: *view,
	cv: *canvas,
	ed: *editor::editor,
	th: *theme::theme,
	now_ns: u64,
	idle_ms: u64,
) pace = {
	const ren = cv.ren;
	const font = cv.font;
	const lh = cv.lh;
	const b = &ed.buf;
	const count = buffer::line_count(b);
	const gw = gutter_w(cv, count);
	const mx = cv.ox + gw + 10.0f32 * cv.scale;
	const my = cv.oy + v.pad_y * cv.scale;
	const first_frame = v.last_ns == 0;

	// Frame time, clamped: after a pause the animations do not "rewind".
	let dt = 0.016f32;
	if (!first_frame && now_ns > v.last_ns) {
		dt = ((now_ns - v.last_ns): f32) / 1000000000.0f32;
	};
	v.last_ns = now_ns;
	if (dt > 0.05f32) {
		dt = 0.05f32;
	};
	if (dt < 0.001f32) {
		dt = 0.001f32;
	};

	const rows = visible_rows(cv, v.pad_y);
	fit_rows(v, rows + 3);
	const line_count = buffer::line_count(b);

	const wrapped = wrap_sync(v, cv, ed);
	if (ed.last.serial != v.seen_serial) {
		register_change(v, ed, font, lh);
	};
	if (wrapped) {
		// the pop and slide animations assume one row per line
		v.fx_on = false;
		v.fx_vshift = 0.0f32;
	};

	// Cursor target in world coordinates.
	const cur_line = buffer::line_of(b, ed.cur);
	const cur_ls = buffer::line_start(b, cur_line);
	let caret_x = 0.0f32;
	let caret_y = 0.0f32;
	if (wrapped) {
		line_segs(v, b, cur_line);
		const ck = seg_of(v, ed.cur);
		caret_x = prefix_width(v, font, b, cur_ls, ed.cur) - prefix_width(v, font, b, cur_ls, v.wseg[ck]);
		caret_y = ((v.wpre[cur_line] + ck): f32) * lh;
	} else {
		caret_x = prefix_width(v, font, b, cur_ls, ed.cur);
		caret_y = (cur_line: f32) * lh;
	};
	const caret_w = CARET_W * cv.scale;

	// Scrolling follows the cursor only when it has moved: with the wheel
	// you can scroll away, and the editor will not pull you back.
	if (ed.cur != v.last_cur) {
		v.last_cur = ed.cur;
		follow(v, cv, caret_x, caret_y, rows, left_pad(cv, line_count));
	};
	const all_rows = total_rows(v, b);
	const max_y = ((all_rows - 1): f32) * lh;
	if (v.target_y > max_y) {
		v.target_y = max_y;
	};
	if (v.target_y < 0.0) {
		v.target_y = 0.0;
	};
	if (v.target_x < 0.0 || wrapped) {
		v.target_x = 0.0;
		if (wrapped) {
			v.scroll_x = 0.0;
			v.vel_x = 0.0;
		};
	};

	// Animation steps. The retro look has none: everything lands at once.
	const dt = if (th.retro) 10.0f32 else dt;
	const old_y = v.scroll_y;
	v.scroll_y = anim::spring(v.scroll_y, &v.vel_y, v.target_y, SCROLL_OMEGA, dt, 0.05f32);
	v.blur_dy = v.scroll_y - old_y;
	v.scroll_x = anim::spring(v.scroll_x, &v.vel_x, v.target_x, SCROLL_X_OMEGA, dt, 0.05f32);

	if (v.fx_pop < 1.0f32) {
		v.fx_pop = anim::clamp01(v.fx_pop + dt / POP_SECONDS);
	};
	v.fx_slide = anim::approach(v.fx_slide, 0.0f32, SLIDE_RATE, dt, 0.2f32);
	v.fx_vshift = anim::approach(v.fx_vshift, 0.0f32, VSHIFT_RATE, dt, 0.2f32);

	if (!v.have_goal || caret_x != v.goal.x || caret_y != v.goal.y) {
		retarget(v, caret_x, caret_y, caret_w, lh);
	};
	step_caret(v, caret_w, lh, dt);

	let goal_k = 0.0f32;
	if (b.length == 0) {
		goal_k = 1.0f32;
	};
	if (first_frame) {
		v.mascot_k = goal_k;
	} else {
		v.mascot_k = anim::approach(v.mascot_k, goal_k, MASCOT_RATE, dt, 0.003f32);
	};

	// The background and panels are drawn by the calling code (ui.ha) before view_frame.
	draw_mascot(v, cv, th);

	// Text and cursor do not spill onto the side margins during horizontal scrolling.
	const clip = irect {
		x = mx: int,
		y = (cv.oy + v.pad_y * cv.scale / 2.0f32): int,
		w = (cv.w - bars_w(v, cv) - (gw + 10.0f32 * cv.scale) - v.pad_x * cv.scale + CARET_W * cv.scale): int,
		h = (cv.h - v.pad_y * cv.scale): int,
	};
	sdl_set_render_clip_rect(ren, &clip);

	const (sel_lo, sel_hi) = editor::selection(ed);
	// Matching bracket next to the cursor (only without a selection).
	let pair: [2]size = [0, 0];
	let have_pair = false;
	if (sel_lo == sel_hi) {
		match (editor::bracket_pair(ed)) {
		case let p: (size, size) =>
			pair = [p.0, p.1];
			have_pair = true;
		case void => void;
		};
	};
	ensure_digits(v, ren, font);
	let sp: [1]u8 = [32];
	const space_w = text_width(font, sp[..]);
	const blur_k = anim::blur_samples(v.blur_dy);

	const first_row = (v.scroll_y / lh): size;
	let last_row = first_row + rows + 1;
	if (last_row > all_rows - 1) {
		last_row = all_rows - 1;
	};
	const first = if (wrapped) vrow_line(v, first_row) else first_row;
	const last = if (wrapped) vrow_line(v, last_row) else last_row;
	for (let line = first; line <= last; line += 1) {
		const ls = buffer::line_start(b, line);
		const le = line_segs(v, b, line);
		const nseg = len(v.wseg);
		const slot = line % len(v.rows);

		const lstate = line_state(v, b, line);
		delete(v.raw[..]);
		buffer::slice_into(b, ls, le, &v.raw);
		if (len(v.find_query) > 0) {
			delete(v.fline[..]);
			append(v.fline, v.raw...)!;
		};
		fill_scratch(v, v.raw);
		refresh_row(v, ren, font, slot, line, v.scratch, lstate);

		const rx = mx - v.scroll_x;
		let ry0 = my + (row_of(v, line): f32) * lh - v.scroll_y;
		if (v.fx_vshift != 0.0f32 && line >= v.fx_vline) {
			ry0 += v.fx_vshift;
		};
		const row = &v.rows[slot];

		for (let k = 0z; k < nseg; k += 1) {
			const ry = ry0 + (k: f32) * lh;
			if (ry + lh < cv.oy || ry > cv.oy + cv.h) {
				continue;
			};
			const last_seg = k + 1 == nseg;
			const sa = v.wseg[k];
			const sz = if (last_seg) le else v.wseg[k + 1];
			let px0 = 0.0f32;
			let px1 = row.w;
			if (wrapped) {
				if (k > 0) {
					px0 = prefix_width(v, font, b, ls, sa);
				};
				if (!last_seg) {
					px1 = prefix_width(v, font, b, ls, sz);
				};
			};
			// where the start of the line would be if it were on this row
			const ox = rx - px0;

			// The selection is drawn under the text.
			if (sel_lo != sel_hi && sel_hi > sa && (if (last_seg) sel_lo <= sz else sel_lo < sz)) {
				const a = if (sel_lo > sa) sel_lo else sa;
				const z = if (sel_hi < sz) sel_hi else sz;
				const x0 = prefix_width(v, font, b, ls, a);
				let x1 = prefix_width(v, font, b, ls, z);
				if (last_seg && sel_hi > le) {
					// The line break is selected too: highlight an "extra" space.
					x1 += space_w;
				};
				if (x1 > x0) {
					const sel = frect { x = ox + x0, y = ry, w = x1 - x0, h = lh };
					sdl_set_render_draw_color(ren, th.selection.r, th.selection.g, th.selection.b, 150);
					sdl_render_fill_rect(ren, &sel);
				};
			};

			// Search matches: a soft rectangle under the text.
			if (len(v.find_query) > 0) {
				const nocase = search::ignore_case(v.find_query);
				const qn = len(v.find_query);
				let at = 0z;
				for (true) {
					const m = match (search::find_next(v.fline, v.find_query, at, nocase)) {
					case let m: size =>
						yield m;
					case void =>
						break;
					};
					at = m + qn;
					const ms = ls + m;
					const me = ms + qn;
					if (me <= sa || ms >= sz) {
						continue;
					};
					const x0 = prefix_width(v, font, b, ls, if (ms > sa) ms else sa);
					const x1 = prefix_width(v, font, b, ls, if (me < sz) me else sz);
					const current = sel_lo == ms && sel_hi == me;
					let alpha: u8 = 70;
					if (current) {
						alpha = 120;
					};
					const mr = frect { x = ox + x0, y = ry + 1.0f32, w = x1 - x0, h = lh - 2.0f32 };
					sdl_set_render_draw_color(ren, th.accent.r, th.accent.g, th.accent.b, alpha);
					sdl_render_fill_rect(ren, &mr);
				};
			};

			// Matching brackets: a soft box around both.
			if (have_pair) {
				for (let q = 0z; q < 2; q += 1) {
					if (pair[q] >= sa && pair[q] < sz) {
						const x0 = prefix_width(v, font, b, ls, pair[q]);
						const x1 = prefix_width(v, font, b, ls, pair[q] + 1);
						const br = frect { x = ox + x0, y = ry + 1.0f32, w = x1 - x0, h = lh - 2.0f32 };
						sdl_set_render_draw_color(ren, th.accent.r, th.accent.g, th.accent.b, 60);
						sdl_render_fill_rect(ren, &br);
						const ul = frect { x = ox + x0, y = ry + lh - 2.0f32 * cv.scale, w = x1 - x0, h = 1.5f32 * cv.scale };
						sdl_set_render_draw_color(ren, th.accent.r, th.accent.g, th.accent.b, 200);
						sdl_render_fill_rect(ren, &ul);
					};
				};
			};

			// Soft highlight of the line with the caret (not while selecting).
			if (line == cur_line && sel_lo == sel_hi) {
				const hl = frect { x = cv.ox, y = ry, w = cv.w - bars_w(v, cv), h = lh };
				sdl_set_render_draw_color(ren, th.fg.r, th.fg.g, th.fg.b, 12);
				sdl_render_fill_rect(ren, &hl);
			};

			draw_row(v, ren, th, row, line, ox, ry, blur_k, v.blur_dy, px0, px1 - px0, wrapped);

			for (let m .. v.marks) {
				if (m.to < sa || m.from > sz || (m.to == m.from && m.from > sz)) {
					continue;
				};
				if (wrapped && ((!last_seg && m.from >= sz) || (k > 0 && m.to == sa && m.from < m.to))) {
					continue;
				};
				const from = if (m.from > sa) m.from else sa;
				let to = if (m.to < sz) m.to else sz;
				if (to <= from) {
					// empty range: underline the character it points at
					to = if (from < sz) buffer::next_cluster(b, from) else from;
				};
				const x0 = prefix_width(v, font, b, ls, from);
				let x1 = prefix_width(v, font, b, ls, to);
				if (x1 - x0 < space_w) {
					x1 = x0 + space_w;
				};
				const col = sev_color(m.sev);
				sdl_set_render_draw_color(ren, col.r, col.g, col.b, 230);
				const step = 2.0f32 * cv.scale;
				const base = ry + lh - 3.0f32 * cv.scale;
				let i = 0z;
				for (let x = x0; x < x1; x += step) {
					const dy = if (i % 2 == 0) 0.0f32 else 1.5f32 * cv.scale;
					const seg = frect { x = ox + x, y = base + dy, w = step, h = 1.6f32 * cv.scale };
					sdl_render_fill_rect(ren, &seg);
					i += 1;
				};
			};
		};
	};

	// Cursor: glow in two layers and a bright core.
	const bl = anim::blink_at(idle_ms);
	if (bl.alpha > 0.0f32) {
		const ox = mx - v.scroll_x;
		const oy = my - v.scroll_y;
		draw_caret(v, ren, ox, oy, th.accent, 0.08f32 * bl.alpha, 6.0f32 * cv.scale);
		draw_caret(v, ren, ox, oy, th.accent, 0.16f32 * bl.alpha, 3.0f32 * cv.scale);
		draw_caret(v, ren, ox, oy, th.accent, bl.alpha, 0.0f32);
	};

	// Line numbers: their own clip, they do not scroll horizontally.
	const gclip = irect { x = cv.ox: int, y = cv.oy: int, w = (gw + 2.0f32): int, h = cv.h: int };
	sdl_set_render_clip_rect(ren, &gclip);
	const dim = theme::rgb {
		r = ((th.fg.r: u32 + th.bg.r: u32 * 2) / 3): u8,
		g = ((th.fg.g: u32 + th.bg.g: u32 * 2) / 3): u8,
		b = ((th.fg.b: u32 + th.bg.b: u32 * 2) / 3): u8,
	};
	for (let line = first; line <= last; line += 1) {
		let ry = my + (row_of(v, line): f32) * lh - v.scroll_y;
		if (v.fx_vshift != 0.0f32 && line >= v.fx_vline) {
			ry += v.fx_vshift;
		};
		const gls = buffer::line_start(b, line);
		const gle = buffer::line_end(b, line);
		let gsev: u8 = 9;
		for (let m .. v.marks) {
			if (m.from <= gle && (m.to >= gls) && m.sev < gsev) {
				gsev = m.sev;
			};
		};
		if (gsev != 9) {
			const gc = sev_color(gsev);
			const d = 5.0f32 * cv.scale;
			const dot = frect { x = cv.ox + 5.0f32 * cv.scale, y = ry + (lh - d) / 2.0f32, w = d, h = d };
			sdl_set_render_draw_color(ren, gc.r, gc.g, gc.b, 255);
			sdl_render_fill_rect(ren, &dot);
		};
		draw_change_bar(v, ren, cv, th, line, gw, ry, lh * (line_rows(v, line): f32));
		if (line == cur_line) {
			draw_number(v, ren, line + 1, cv.ox + gw - 14.0f32 * cv.scale, ry, lh, th.accent, 255);
		} else {
			draw_number(v, ren, line + 1, cv.ox + gw - 14.0f32 * cv.scale, ry, lh, dim, 190);
		};
	};
	// A thin divider between the numbers and the text.
	const dv = frect { x = cv.ox + gw, y = cv.oy, w = 1.0f32, h = cv.h };
	sdl_set_render_draw_color(ren, th.fg.r, th.fg.g, th.fg.b, 14);
	sdl_render_fill_rect(ren, &dv);

	sdl_set_render_clip_rect(ren, null);
	draw_bars(v, cv, ed, th, cur_line);

	// Is the next frame needed immediately?
	let moving = false;
	if (anim::absf(v.scroll_y - v.target_y) > 0.01f32
			|| anim::absf(v.scroll_x - v.target_x) > 0.01f32) {
		moving = true;
	};
	for (let i = 0z; i < 4; i += 1) {
		const tx = v.goal.x + CORNER_U[i] * caret_w;
		const ty = v.goal.y + CORNER_V[i] * lh;
		if (anim::absf(v.caret[i].x - tx) > 0.01f32 || anim::absf(v.caret[i].y - ty) > 0.01f32) {
			moving = true;
		};
	};
	if (v.fx_pop < 1.0f32 || v.fx_slide != 0.0f32 || v.fx_vshift != 0.0f32) {
		moving = true;
	};
	if (anim::absf(v.mascot_k - goal_k) > 0.001f32) {
		moving = true;
	};
	const lex_more = v.lex_short;
	v.lex_short = false;
	return pace { animating = moving || lex_more, wake_ms = bl.wait_ms };
};

// Resets the view state when the document changes (a different file).
fn view_reset(v: *view) void = {
	view_invalidate(v);
	v.scroll_x = 0.0;
	v.scroll_y = 0.0;
	v.target_x = 0.0;
	v.target_y = 0.0;
	v.vel_x = 0.0;
	v.vel_y = 0.0;
	v.have_goal = false;
	v.last_cur = 0;
	v.seen_serial = 0;
	v.states_n = 0;
	v.fx_on = false;
	v.fx_pop = 1.0;
	v.fx_slide = 0.0;
	v.fx_vshift = 0.0;
	v.wvalid = false;
};
