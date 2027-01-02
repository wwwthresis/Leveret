// Terminal panel: a real shell on a pseudo-terminal, drawn as a grid of glyphs at the bottom.

use anim;
use os;
use strings;
use term;
use theme;
use types::c;

def TERM_HEAD: f32 = 30.0;
def TERM_PAD: f32 = 12.0;
def TERM_MIN_FRAC: f32 = 0.15;
def TERM_MAX_FRAC: f32 = 0.8;

type gentry = struct {
	ch: u32,
	tex: nullable *opaque,
	w: f32,
	h: f32,
};

type tpanel = struct {
	scr: nullable *term::screen,
	pty: term::pty,
	running: bool,
	open: bool,
	focus: bool,
	// slide animation, 0 closed .. 1 open
	k: f32,
	// share of the editor area the panel takes
	frac: f32,
	cols: size,
	rows: size,
	cell_w: f32,
	cell_h: f32,
	// glyph textures of the font in `atlas_font`
	atlas: []gentry,
	atlas_font: nullable *opaque,
	// where the panel was drawn last, for the mouse
	x: f32,
	y: f32,
	w: f32,
	h: f32,
	// selection in screen cells: (row, col) of both ends
	sel: bool,
	sel_ar: size,
	sel_ac: size,
	sel_br: size,
	sel_bc: size,
	selecting: bool,
	resizing: bool,
	// keep polling quickly until this tick (after typing, the echo is about to arrive)
	fast_until: u64,
	// The shell ended; the panel says so until it is reopened.
	exited: bool,
	// a command to put on the prompt once the shell is ready, never followed by Enter
	pending: str,
	pending_due: u64,
};

fn tpanel_new() tpanel = tpanel {
	scr = null,
	pty = term::pty { fd = -1, pid = 0, dead = true },
	running = false, open = false, focus = false, k = 0.0, frac = 0.34,
	cols = 0, rows = 0, cell_w = 0.0, cell_h = 0.0,
	atlas = [], atlas_font = null,
	x = 0.0, y = 0.0, w = 0.0, h = 0.0,
	sel = false, sel_ar = 0, sel_ac = 0, sel_br = 0, sel_bc = 0,
	selecting = false, resizing = false, fast_until = 0, exited = false,
	pending = "", pending_due = 0,
};

fn tpanel_finish(t: *tpanel) void = {
	if (t.running) {
		term::close(&t.pty);
	};
	match (t.scr) {
	case let s: *term::screen =>
		term::finish(s);
		free(s);
	case null => void;
	};
	atlas_clear(t);
	free(t.atlas);
	pending_drop(t);
};

fn atlas_clear(t: *tpanel) void = {
	for (let i = 0z; i < len(t.atlas); i += 1) {
		match (t.atlas[i].tex) {
		case let x: *opaque =>
			sdl_destroy_texture(x);
		case null => void;
		};
	};
	delete(t.atlas[..]);
};

// ---- process ----

fn shell_argv() []str = {
	let sh = "/bin/sh";
	match (os::getenv("SHELL")) {
	case let s: str =>
		if (len(s) > 0) {
			sh = s;
		};
	case void => void;
	};
	// built on the heap: a slice literal would die with this frame
	let argv: []str = [];
	append(argv, sh)!;
	return argv;
};

fn tpanel_start(a: *app) void = {
	const t = &a.term;
	if (t.running) {
		return;
	};
	if (t.cols == 0) {
		t.cols = 80;
		t.rows = 24;
	};
	let cwd = a.root;
	if (len(cwd) == 0) {
		match (os::getenv("HOME")) {
		case let h: str =>
			cwd = h;
		case void => void;
		};
	};
	const argv = shell_argv();
	defer free(argv);
	match (term::spawn(argv, cwd, t.cols: u16, t.rows: u16)) {
	case let p: term::pty =>
		t.pty = p;
		t.running = true;
		t.exited = false;
	case term::error =>
		say(a, "Could not start the shell");
		return;
	};
	match (t.scr) {
	case let s: *term::screen =>
		term::finish(s);
		free(s);
	case null => void;
	};
	const s = alloc(term::new(t.cols, t.rows))!;
	t.scr = s;
	t.sel = false;
};

// Reads what the shell printed. True when there was anything (the panel needs a redraw).
fn tpanel_poll(t: *tpanel) bool = {
	if (!t.running) {
		return false;
	};
	const s = match (t.scr) {
	case let s: *term::screen =>
		yield s;
	case null =>
		return false;
	};
	let buf: [16384]u8 = [0...];
	let got = false;
	for (let round = 0z; round < 16; round += 1) {
		const n = term::read(&t.pty, buf[..]);
		if (n == 0) {
			break;
		};
		got = true;
		term::feed(s, buf[..n]);
	};
	if (len(t.pending) > 0) {
		// wait until a starting shell has printed its prompt and gone quiet
		const now = sdl_get_ticks();
		if (got) {
			t.pending_due = now + 300;
		} else if (t.pending_due != 0 && now >= t.pending_due && !term::busy(&t.pty)) {
			// Ctrl+E Ctrl+U: never glue the command to a half-typed line
			term_send(t, [0x05, 0x15]);
			term_send(t, strings::toutf8(t.pending));
			pending_drop(t);
		};
	};
	if (len(s.reply) > 0) {
		term::write(&t.pty, s.reply);
		delete(s.reply[..]);
	};
	if (!term::alive(&t.pty)) {
		// leave what the shell printed last on screen, the user may want to read it
		term::close(&t.pty);
		t.running = false;
		t.exited = true;
		return true;
	};
	return got;
};

fn term_send(t: *tpanel, data: []u8) void = {
	if (!t.running) {
		return;
	};
	term::write(&t.pty, data);
	t.fast_until = sdl_get_ticks() + 400;
	match (t.scr) {
	case let s: *term::screen =>
		s.view = 0;
	case null => void;
	};
};

fn pending_drop(t: *tpanel) void = {
	if (len(t.pending) > 0) {
		free(t.pending);
		t.pending = "";
	};
};

// Puts cmd on the shell prompt and leaves it there for the user to read and run.
fn tpanel_type(a: *app, cmd: str) void = {
	const t = &a.term;
	t.open = true;
	t.focus = true;
	const fresh = !t.running;
	if (fresh) {
		tpanel_start(a);
		if (!t.running) {
			return;
		};
	} else if (term::busy(&t.pty)) {
		say(a, "The terminal is busy: finish what runs there first");
		return;
	};
	pending_drop(t);
	t.pending = strings::dup(cmd)!;
	t.pending_due = if (fresh) 0u64 else sdl_get_ticks();
};

// ---- opening and layout ----

fn tpanel_toggle(a: *app) void = {
	const t = &a.term;
	if (!t.open) {
		t.open = true;
		t.focus = true;
		if (!t.running) {
			tpanel_start(a);
		};
	} else if (!t.focus) {
		t.focus = true;
	} else {
		t.open = false;
		t.focus = false;
	};
};

// Pixels the panel takes from an editor area of height h (0 while closed).
fn tpanel_height(t: *tpanel, area_h: f32, dt: f32) f32 = {
	const goal = if (t.open) 1.0f32 else 0.0f32;
	t.k = anim::approach(t.k, goal, 18.0f32, dt, 0.004f32);
	if (t.k <= 0.0f32) {
		return 0.0f32;
	};
	return area_h * t.frac * t.k;
};

fn tpanel_busy(t: *tpanel) bool = {
	return (t.open && t.k < 1.0f32) || (!t.open && t.k > 0.0f32);
};

// ---- colors ----

const ANSI: [_]theme::rgb = [
	theme::rgb { r = 40, g = 42, b = 46 },
	theme::rgb { r = 224, g = 108, b = 117 },
	theme::rgb { r = 152, g = 195, b = 121 },
	theme::rgb { r = 229, g = 192, b = 123 },
	theme::rgb { r = 97, g = 175, b = 239 },
	theme::rgb { r = 198, g = 120, b = 221 },
	theme::rgb { r = 86, g = 182, b = 194 },
	theme::rgb { r = 200, g = 204, b = 212 },
	theme::rgb { r = 92, g = 99, b = 112 },
	theme::rgb { r = 240, g = 130, b = 140 },
	theme::rgb { r = 170, g = 215, b = 140 },
	theme::rgb { r = 245, g = 210, b = 140 },
	theme::rgb { r = 120, g = 190, b = 250 },
	theme::rgb { r = 215, g = 140, b = 235 },
	theme::rgb { r = 110, g = 200, b = 210 },
	theme::rgb { r = 235, g = 238, b = 245 },
];

fn palette(n: u32) theme::rgb = {
	if (n < 16) {
		return ANSI[n];
	};
	if (n < 232) {
		const i = n - 16;
		const lv = [0u8, 95, 135, 175, 215, 255];
		return theme::rgb { r = lv[i / 36], g = lv[(i / 6) % 6], b = lv[i % 6] };
	};
	const g = (8 + (n - 232) * 10): u8;
	return theme::rgb { r = g, g = g, b = g };
};

fn cell_color(c: u32, default: theme::rgb) theme::rgb = {
	if (c & 0xff000000 == term::RGB) {
		return theme::rgb { r = ((c >> 16) & 0xff): u8, g = ((c >> 8) & 0xff): u8, b = (c & 0xff): u8 };
	};
	if (c & 0xff000000 == term::INDEXED) {
		return palette(c & 0xff);
	};
	return default;
};

// ---- glyphs ----

fn term_glyph(t: *tpanel, ren: *opaque, font: *opaque, ch: u32) *gentry = {
	for (let i = 0z; i < len(t.atlas); i += 1) {
		if (t.atlas[i].ch == ch) {
			return &t.atlas[i];
		};
	};
	let g = gentry { ch = ch, tex = null, w = 0.0, h = 0.0 };
	match (strings::fromrunes([ch: rune])) {
	case let s: str =>
		defer free(s);
		const b = strings::toutf8(s);
		const white = color { r = 255, g = 255, b = 255, a = 255 };
		match (ttf_render_text_blended(font, &b[0]: *const c::char, len(b), white)) {
		case let surf: *opaque =>
			g.tex = sdl_create_texture_from_surface(ren, surf);
			sdl_destroy_surface(surf);
		case null => void;
		};
	case => void;
	};
	match (g.tex) {
	case let x: *opaque =>
		sdl_get_texture_size(x, &g.w, &g.h);
	case null => void;
	};
	append(t.atlas, g)!;
	return &t.atlas[len(t.atlas) - 1];
};

// ---- drawing ----

fn tpanel_draw(a: *app, full: *canvas, th: *theme::theme, area: layout, height: f32) void = {
	const t = &a.term;
	if (height < 2.0f32) {
		t.h = 0.0;
		return;
	};
	const ren = full.ren;
	const s = full.scale;
	const font = a.efont;

	// metrics follow the editor font
	if (t.atlas_font != (font: nullable *opaque)) {
		atlas_clear(t);
		t.atlas_font = font;
		let w = 0;
		let h = 0;
		const m = strings::toutf8("M");
		ttf_get_string_size(font, &m[0]: *const c::char, 1, &w, &h);
		t.cell_w = if (w > 0) w: f32 else 10.0f32;
		t.cell_h = ttf_get_font_line_skip(font): f32;
	};

	const x0 = area.x;
	const y0 = area.y + area.h - height;
	t.x = x0;
	t.y = y0;
	t.w = area.w;
	t.h = height;

	const bg = mix(th.bg, theme::rgb { r = 0, g = 0, b = 0 }, 0.28f32);
	fill(ren, x0, y0, area.w, height, bg, 0.97f32);
	// header
	const head = TERM_HEAD * s;
	const edge = if (t.focus) th.accent else mix(th.bg, th.fg, 0.18f32);
	fill(ren, x0, y0, area.w, (if (t.focus) 2.0f32 else 1.0f32) * s, edge, 1.0f32);
	fill(ren, x0, y0 + head - 1.0f32, area.w, 1.0f32, mix(bg, th.fg, 0.08f32), 1.0f32);
	const dim = mix(th.fg, th.bg, 0.4f32);
	var_title(a, full, th, x0 + TERM_PAD * s, y0 + (head - full.lh) / 2.0f32 + 1.0f32 * s, dim);
	const close_w = text_w(&a.u, full, "x");
	draw_text(&a.u, full, "x", x0 + area.w - TERM_PAD * s - close_w, y0 + (head - full.lh) / 2.0f32 + 1.0f32 * s, dim, 1.0f32);

	const gx = x0 + TERM_PAD * s;
	const gy = y0 + head + 4.0f32 * s;
	const cols = ((area.w - 2.0f32 * TERM_PAD * s) / t.cell_w): size;
	const rows = if (height - head - 8.0f32 * s > t.cell_h) ((height - head - 8.0f32 * s) / t.cell_h): size else 1z;
	if (cols >= 2 && (cols != t.cols || rows != t.rows)) {
		t.cols = cols;
		t.rows = rows;
		match (t.scr) {
		case let sc: *term::screen =>
			term::resize_grid(sc, cols, rows);
			if (t.running) {
				term::resize_pty(&t.pty, cols: u16, rows: u16);
			};
		case null => void;
		};
	};
	const sc = match (t.scr) {
	case let sc: *term::screen =>
		yield sc;
	case null =>
		return;
	};

	for (let r = 0z; r < sc.rows && r < rows; r += 1) {
		const cells = term::line(sc, r);
		const y = gy + (r: f32) * t.cell_h;
		// backgrounds first, in runs
		let c0 = 0z;
		for (c0 < sc.cols && c0 < len(cells)) {
			const b = cell_bg(&cells[c0], th, bg);
			let c1 = c0 + 1;
			for (c1 < sc.cols && c1 < len(cells) && cells[c1].attr & term::REVERSE == cells[c0].attr & term::REVERSE && cells[c1].bg == cells[c0].bg && (cells[c1].attr & term::REVERSE == 0 || cells[c1].fg == cells[c0].fg)) {
				c1 += 1;
			};
			match (b) {
			case let col: theme::rgb =>
				fill(ren, gx + (c0: f32) * t.cell_w, y, ((c1 - c0): f32) * t.cell_w, t.cell_h, col, 1.0f32);
			case void => void;
			};
			c0 = c1;
		};
		for (let c = 0z; c < sc.cols && c < len(cells); c += 1) {
			if (in_selection(t, r, c)) {
				fill(ren, gx + (c: f32) * t.cell_w, y, t.cell_w, t.cell_h, th.accent, 0.35f32);
			};
			const cl = cells[c];
			if (cl.ch == 0 || cl.ch == ' ') {
				if (cl.attr & term::UNDERLINE != 0) {
					fill(ren, gx + (c: f32) * t.cell_w, y + t.cell_h - 2.0f32 * s, t.cell_w, 1.0f32 * s, th.fg, 1.0f32);
				};
				continue;
			};
			const fg = cell_fg(&cl, th, bg);
			const g = term_glyph(t, ren, font, cl.ch);
			match (g.tex) {
			case let tex: *opaque =>
				sdl_set_texture_color_mod(tex, fg.r, fg.g, fg.b);
				sdl_set_texture_alpha_mod(tex, if (cl.attr & term::DIM != 0) 150u8 else 255u8);
				const dst = frect { x = gx + (c: f32) * t.cell_w, y = y, w = g.w, h = g.h };
				sdl_render_texture(ren, tex, null, &dst);
			case null => void;
			};
			if (cl.attr & term::UNDERLINE != 0) {
				fill(ren, gx + (c: f32) * t.cell_w, y + t.cell_h - 2.0f32 * s, t.cell_w, 1.0f32 * s, fg, 1.0f32);
			};
			if (cl.attr & term::STRIKE != 0) {
				fill(ren, gx + (c: f32) * t.cell_w, y + t.cell_h / 2.0f32, t.cell_w, 1.0f32 * s, fg, 1.0f32);
			};
		};
	};

	// cursor
	if (sc.cursor_visible && sc.view == 0 && sc.cy < rows && t.running) {
		const cx = gx + (sc.cx: f32) * t.cell_w;
		const cy = gy + (sc.cy: f32) * t.cell_h;
		if (t.focus) {
			fill(ren, cx, cy, t.cell_w, t.cell_h, th.accent, 0.9f32);
			const cl = sc.cells[sc.cy * sc.cols + sc.cx];
			if (cl.ch != 0 && cl.ch != ' ') {
				const g = term_glyph(t, ren, font, cl.ch);
				match (g.tex) {
				case let tex: *opaque =>
					sdl_set_texture_color_mod(tex, bg.r, bg.g, bg.b);
					sdl_set_texture_alpha_mod(tex, 255u8);
					const dst = frect { x = cx, y = cy, w = g.w, h = g.h };
					sdl_render_texture(ren, tex, null, &dst);
				case null => void;
				};
			};
		} else {
			fill(ren, cx, cy, t.cell_w, 1.0f32 * s, th.accent, 0.8f32);
			fill(ren, cx, cy + t.cell_h - 1.0f32 * s, t.cell_w, 1.0f32 * s, th.accent, 0.8f32);
			fill(ren, cx, cy, 1.0f32 * s, t.cell_h, th.accent, 0.8f32);
			fill(ren, cx + t.cell_w - 1.0f32 * s, cy, 1.0f32 * s, t.cell_h, th.accent, 0.8f32);
		};
	};
	if (sc.view > 0) {
		const label = "scrolled back";
		const lw = text_w(&a.u, full, label);
		draw_text(&a.u, full, label, x0 + area.w - lw - TERM_PAD * s - 20.0f32 * s, y0 + head + 6.0f32 * s, th.accent, 0.9f32);
	};
	if (t.exited) {
		const msg = "[shell exited, press Enter to restart]";
		draw_text(&a.u, full, msg, gx, y0 + height - full.lh - 8.0f32 * s, th.accent, 0.9f32);
	};
};

fn var_title(a: *app, full: *canvas, th: *theme::theme, x: f32, y: f32, col: theme::rgb) void = {
	const t = &a.term;
	let name = "terminal";
	match (t.scr) {
	case let sc: *term::screen =>
		if (len(sc.title) > 0) {
			name = sc.title;
		};
	case null => void;
	};
	// keep the end of a long title (the directory is the interesting part), leave room for the x
	const room = t.w - 90.0f32 * full.scale;
	const bytes = strings::toutf8(name);
	let skip = 0z;
	let shown = strings::dup(name)!;
	for (text_w(&a.u, full, shown) > room && skip < len(bytes)) {
		skip += 1;
		for (skip < len(bytes) && bytes[skip] & 0xc0 == 0x80) {
			skip += 1;
		};
		free(shown);
		shown = strings::concat("…", strings::fromutf8_unsafe(bytes[skip..]))!;
	};
	defer free(shown);
	draw_text(&a.u, full, shown, x, y, col, 1.0f32);
};

fn cell_fg(cl: *term::cell, th: *theme::theme, panel: theme::rgb) theme::rgb = {
	if (cl.attr & term::REVERSE != 0) {
		return cell_color(cl.bg, panel);
	};
	let col = cell_color(cl.fg, th.fg);
	// bold text with one of the first eight colors turns bright, the way terminals usually do
	if (cl.attr & term::BOLD != 0 && cl.fg & 0xff000000 == term::INDEXED && cl.fg & 0xff < 8) {
		col = palette((cl.fg & 0xff) + 8);
	};
	return col;
};

// None when the cell has the plain panel background.
fn cell_bg(cl: *term::cell, th: *theme::theme, panel: theme::rgb) (theme::rgb | void) = {
	if (cl.attr & term::REVERSE != 0) {
		return cell_color(cl.fg, th.fg);
	};
	if (cl.bg == 0) {
		return;
	};
	return cell_color(cl.bg, panel);
};

// ---- selection ----

fn in_selection(t: *tpanel, r: size, c: size) bool = {
	if (!t.sel) {
		return false;
	};
	let r0 = t.sel_ar;
	let c0 = t.sel_ac;
	let r1 = t.sel_br;
	let c1 = t.sel_bc;
	if (r0 > r1 || (r0 == r1 && c0 > c1)) {
		const tr = r0;
		const tc = c0;
		r0 = r1;
		c0 = c1;
		r1 = tr;
		c1 = tc;
	};
	if (r < r0 || r > r1) {
		return false;
	};
	if (r == r0 && c < c0) {
		return false;
	};
	if (r == r1 && c > c1) {
		return false;
	};
	return true;
};

fn selected_text(t: *tpanel) str = {
	let out: []u8 = [];
	const sc = match (t.scr) {
	case let sc: *term::screen =>
		yield sc;
	case null =>
		return strings::dup("")!;
	};
	for (let r = 0z; r < sc.rows; r += 1) {
		const cells = term::line(sc, r);
		let line: []u8 = [];
		let any = false;
		for (let c = 0z; c < len(cells) && c < sc.cols; c += 1) {
			if (!in_selection(t, r, c)) {
				continue;
			};
			any = true;
			const ch = if (cells[c].ch == 0) ' ': u32 else cells[c].ch;
			match (strings::fromrunes([ch: rune])) {
			case let s: str =>
				append(line, strings::toutf8(s)...)!;
				free(s);
			case => void;
			};
		};
		if (!any) {
			free(line);
			continue;
		};
		// the unused tail of a row is not part of the text
		for (len(line) > 0 && line[len(line) - 1] == ' ') {
			delete(line[len(line) - 1]);
		};
		if (len(out) > 0) {
			append(out, '\n')!;
		};
		append(out, line...)!;
		free(line);
	};
	return strings::fromutf8_unsafe(out);
};

fn cell_at(t: *tpanel, x: f32, y: f32, scale: f32) (size, size) = {
	const gx = t.x + TERM_PAD * scale;
	const gy = t.y + TERM_HEAD * scale + 4.0f32 * scale;
	let c = if (x > gx) ((x - gx) / t.cell_w): size else 0z;
	let r = if (y > gy) ((y - gy) / t.cell_h): size else 0z;
	if (c >= t.cols) {
		c = if (t.cols > 0) t.cols - 1 else 0;
	};
	if (r >= t.rows) {
		r = if (t.rows > 0) t.rows - 1 else 0;
	};
	return (r, c);
};

fn in_panel(t: *tpanel, x: f32, y: f32) bool =
	t.open && t.h > 0.0f32 && x >= t.x && x < t.x + t.w && y >= t.y && y < t.y + t.h;

// Mouse press inside the panel. Returns true when the panel took it.
fn tpanel_down(a: *app, x: f32, y: f32) bool = {
	const t = &a.term;
	if (!in_panel(t, x, y)) {
		return false;
	};
	const s = a.scale;
	t.focus = true;
	if (y < t.y + 6.0f32 * s) {
		t.resizing = true;
		return true;
	};
	if (y < t.y + TERM_HEAD * s) {
		if (x > t.x + t.w - 40.0f32 * s) {
			t.open = false;
			t.focus = false;
		};
		return true;
	};
	const (r, c) = cell_at(t, x, y, s);
	t.sel = false;
	t.sel_ar = r;
	t.sel_ac = c;
	t.sel_br = r;
	t.sel_bc = c;
	t.selecting = true;
	return true;
};

fn tpanel_move(a: *app, x: f32, y: f32, area_h: f32, area_bottom: f32) void = {
	const t = &a.term;
	if (t.resizing) {
		const h = area_bottom - y;
		const f = h / area_h;
		t.frac = if (f < TERM_MIN_FRAC) TERM_MIN_FRAC else if (f > TERM_MAX_FRAC) TERM_MAX_FRAC else f;
	} else if (t.selecting) {
		const (r, c) = cell_at(t, x, y, a.scale);
		t.sel_br = r;
		t.sel_bc = c;
		t.sel = true;
	};
};

fn tpanel_up(t: *tpanel) void = {
	t.selecting = false;
	t.resizing = false;
};

fn tpanel_wheel(t: *tpanel, dy: f32) void = {
	match (t.scr) {
	case let sc: *term::screen =>
		term::scroll_view(sc, (dy * 3.0f32): int);
	case null => void;
	};
};

fn tpanel_copy(a: *app) void = {
	const t = &a.term;
	if (!t.sel) {
		return;
	};
	const text = selected_text(t);
	defer free(text);
	const cs = c::fromstr(text)!;
	defer free(cs);
	sdl_set_clipboard_text(cs);
};

fn tpanel_paste(a: *app) void = {
	const t = &a.term;
	match (sdl_get_clipboard_text()) {
	case let p: *[*]u8 =>
		let n = 0z;
		for (p[n] != 0) {
			n += 1;
		};
		const sc = t.scr;
		let bracketed = false;
		match (sc) {
		case let sc: *term::screen =>
			bracketed = sc.bracketed_paste;
		case null => void;
		};
		if (bracketed) {
			term_send(t, strings::toutf8("\x1b[200~"));
		};
		term_send(t, p[0..n]);
		if (bracketed) {
			term_send(t, strings::toutf8("\x1b[201~"));
		};
		sdl_free(p: *opaque);
	case null => void;
	};
};

// ---- keyboard ----

fn csi_key(t: *tpanel, final: u8, mods: u16, app_mode: bool) void = {
	// xterm modifier parameter: 1 + shift(1) + alt(2) + ctrl(4)
	let m = 1u8;
	if (mods & KMOD_SHIFT != 0) {
		m += 1;
	};
	if (mods & KMOD_ALT != 0) {
		m += 2;
	};
	if (mods & KMOD_CTRL != 0) {
		m += 4;
	};
	let out: []u8 = [];
	defer free(out);
	if (m > 1) {
		append(out, strings::toutf8("\x1b[1;")...)!;
		append(out, '0' + m)!;
		append(out, final)!;
	} else if (app_mode) {
		append(out, strings::toutf8("\x1bO")...)!;
		append(out, final)!;
	} else {
		append(out, strings::toutf8("\x1b[")...)!;
		append(out, final)!;
	};
	term_send(t, out);
};

fn tilde_key(t: *tpanel, n: str, mods: u16) void = {
	let out: []u8 = [];
	defer free(out);
	append(out, strings::toutf8("\x1b[")...)!;
	append(out, strings::toutf8(n)...)!;
	if (mods & (KMOD_SHIFT | KMOD_ALT | KMOD_CTRL) != 0) {
		let m = 1u8;
		if (mods & KMOD_SHIFT != 0) {
			m += 1;
		};
		if (mods & KMOD_ALT != 0) {
			m += 2;
		};
		if (mods & KMOD_CTRL != 0) {
			m += 4;
		};
		append(out, ';')!;
		append(out, '0' + m)!;
	};
	append(out, '~')!;
	term_send(t, out);
};

// Key press while the terminal has the focus. True when it was used.
fn tpanel_key(a: *app, k: key_event) bool = {
	const t = &a.term;
	const ctrl = (k.mods & KMOD_CTRL) != 0;
	const shift = (k.mods & KMOD_SHIFT) != 0;
	const alt = (k.mods & KMOD_ALT) != 0;
	if (ctrl && k.key == SDLK_GRAVE) {
		tpanel_toggle(a);
		return true;
	};
	if (t.exited && k.key == SDLK_RETURN) {
		tpanel_start(a);
		return true;
	};
	if (ctrl && shift && (k.key == SDLK_C || k.key == SDLK_C - 0x20)) {
		tpanel_copy(a);
		return true;
	};
	if (ctrl && shift && (k.key == SDLK_V || k.key == 0x56)) {
		tpanel_paste(a);
		return true;
	};
	if (!t.running) {
		return true;
	};
	let app_cursor = false;
	match (t.scr) {
	case let sc: *term::screen =>
		app_cursor = sc.app_cursor;
	case null => void;
	};
	switch (k.key) {
	case SDLK_RETURN =>
		term_send(t, [13]);
	case SDLK_BACKSPACE =>
		term_send(t, if (alt) [0x1b, 0x7f] else [0x7f]);
	case SDLK_TAB =>
		if (shift) {
			term_send(t, strings::toutf8("\x1b[Z"));
		} else {
			term_send(t, [9]);
		};
	case SDLK_ESCAPE =>
		term_send(t, [0x1b]);
	case SDLK_UP =>
		csi_key(t, 'A', k.mods, app_cursor);
	case SDLK_DOWN =>
		csi_key(t, 'B', k.mods, app_cursor);
	case SDLK_RIGHT =>
		csi_key(t, 'C', k.mods, app_cursor);
	case SDLK_LEFT =>
		csi_key(t, 'D', k.mods, app_cursor);
	case SDLK_HOME =>
		csi_key(t, 'H', k.mods, app_cursor);
	case SDLK_END =>
		csi_key(t, 'F', k.mods, app_cursor);
	case SDLK_PAGEUP =>
		if (shift) {
			match (t.scr) {
			case let sc: *term::screen =>
				term::scroll_view(sc, (sc.rows / 2): int);
			case null => void;
			};
		} else {
			tilde_key(t, "5", k.mods);
		};
	case SDLK_PAGEDOWN =>
		if (shift) {
			match (t.scr) {
			case let sc: *term::screen =>
				term::scroll_view(sc, -((sc.rows / 2): int));
			case null => void;
			};
		} else {
			tilde_key(t, "6", k.mods);
		};
	case SDLK_DELETE =>
		tilde_key(t, "3", k.mods);
	case SDLK_INSERT =>
		tilde_key(t, "2", k.mods);
	case =>
		if (k.key >= SDLK_F1 && k.key <= SDLK_F1 + 11) {
			const codes = ["P", "Q", "R", "S"];
			const n = k.key - SDLK_F1;
			if (n < 4) {
				term_send(t, strings::toutf8("\x1bO"));
				term_send(t, strings::toutf8(codes[n]));
			} else {
				const nums = ["15", "17", "18", "19", "20", "21", "23", "24"];
				tilde_key(t, nums[n - 4], k.mods);
			};
			return true;
		};
		if (ctrl && !shift && k.key >= 0x61 && k.key <= 0x7a) {
			term_send(t, [(k.key - 0x60): u8]);
			return true;
		};
		if (ctrl && k.key == SDLK_SPACE) {
			term_send(t, [0]);
			return true;
		};
		if (ctrl && k.key >= 0x5b && k.key <= 0x5d) {
			term_send(t, [(k.key - 0x40): u8]);
			return true;
		};
		// Alt+letter arrives as ESC + letter; plain characters come through the text event
		if (alt && !ctrl && k.key >= 0x20 && k.key < 0x7f) {
			term_send(t, [0x1b, k.key: u8]);
			return true;
		};
	};
	return true;
};

fn tpanel_text(t: *tpanel, text: []u8) void = {
	if (!t.running) {
		return;
	};
	t.sel = false;
	term_send(t, text);
};
