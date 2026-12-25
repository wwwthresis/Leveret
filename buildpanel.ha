// Build output panel above the terminal, and the compiler messages shown in the editor.

use anim;
use buffer;
use builder;
use types::c;
use config;
use editor;
use fmt;
use strings;
use theme;
use trust;
use session;

def BP_HEAD: f32 = 26.0f32;
def BP_PAD: f32 = 10.0f32;
def BP_MIN_FRAC: f32 = 0.12f32;
def BP_MAX_FRAC: f32 = 0.7f32;

type brow = struct {
	from: size,
	to: size,
	// 0 plain line, else the severity of the message on it
	sev: u8,
	tex: nullable *opaque,
	w: f32,
	h: f32,
};

type bpanel = struct {
	open: bool,
	// slide animation, 0 closed .. 1 open
	k: f32,
	frac: f32,
	run: builder::run,
	has_run: bool,
	// the run in progress was started by a save, not by the user
	quiet: bool,
	rows: []brow,
	font: nullable *opaque,
	row_h: f32,
	diags: []builder::diag,
	errors: size,
	warns: size,
	scroll: f32,
	stick: bool,
	started: u64,
	took: u64,
	hover: i64,
	// the next problem F8 goes to
	next: size,
	// the diagnostics of this file were placed against this edit
	mark_path: str,
	mark_serial: u64,
	resizing: bool,
	// where the panel was drawn, for the mouse
	x: f32,
	y: f32,
	w: f32,
	h: f32,
	area_h: f32,
	btn_x: [3]f32,
	btn_w: [3]f32,
	build_cmd: str,
	check_cmd: str,
	// a command waiting for the answer to "trust this folder?", and the dialog title made from it
	pending: str,
	ask: str,
	// the skipped-check notice was shown
	warned: bool,
};

fn bpanel_new() bpanel = bpanel {
	open = false, k = 0.0, frac = 0.3,
	run = builder::run { cmd = "", fd = -1, pid = 0, out = [], running = false, code = 0, truncated = false, eof = true },
	has_run = false, quiet = false, rows = [], font = null, row_h = 0.0,
	diags = [], errors = 0, warns = 0, scroll = 0.0, stick = true,
	started = 0, took = 0, hover = -1, next = 0, mark_path = "", mark_serial = 0,
	resizing = false, x = 0.0, y = 0.0, w = 0.0, h = 0.0, area_h = 1.0,
	btn_x = [0.0...], btn_w = [0.0...],
	build_cmd = "", check_cmd = "", pending = "", ask = "", warned = false,
};

fn bpanel_configure(b: *bpanel, cfg: *config::config) void = {
	free(b.build_cmd);
	free(b.check_cmd);
	b.build_cmd = strings::dup(cfg.build)!;
	b.check_cmd = strings::dup(cfg.check)!;
};

fn bpanel_finish(b: *bpanel) void = {
	if (b.has_run) {
		builder::finish(&b.run);
	};
	rows_clear(b);
	free(b.rows);
	builder::diags_free(b.diags);
	free(b.mark_path);
	free(b.build_cmd);
	free(b.check_cmd);
	free(b.pending);
	free(b.ask);
};

fn rows_clear(b: *bpanel) void = {
	for (let r .. b.rows) {
		match (r.tex) {
		case let t: *opaque =>
			sdl_destroy_texture(t);
		case null => void;
		};
	};
	delete(b.rows[..]);
};

fn in_bpanel(b: *bpanel, x: f32, y: f32) bool =
	b.open && b.h > 0.0f32 && x >= b.x && x < b.x + b.w && y >= b.y && y < b.y + b.h;

// ---- running ----

fn root_of(a: *app) str = {
	if (len(a.root) > 0) {
		return a.root;
	};
	const p = cur(a).path;
	match (strings::rindex(p, '/')) {
	case let i: size =>
		// rindex counts bytes, so cut bytes
		return strings::fromutf8_unsafe(strings::toutf8(p)[..i]);
	case =>
		return "";
	};
};

fn build_begin(a: *app, cmd: str, quiet: bool) void = {
	const b = &a.bp;
	const root = root_of(a);
	if (len(root) == 0) {
		return;
	};
	if (b.has_run) {
		builder::finish(&b.run);
		b.has_run = false;
	};
	match (builder::start(cmd, root)) {
	case let r: builder::run =>
		b.run = r;
		b.has_run = true;
	case let e: str =>
		say(a, e);
		return;
	};
	b.quiet = quiet;
	b.started = sdl_get_ticks();
	b.took = 0;
	b.stick = true;
	b.scroll = 0.0f32;
	rows_clear(b);
};

// Ctrl+Shift+B: the full build, panel open.
fn build_run(a: *app) void = {
	const b = &a.bp;
	const root = root_of(a);
	if (len(root) == 0) {
		say(a, "Open a folder to build it");
		return;
	};
	let cmd = if (len(b.build_cmd) > 0) strings::dup(b.build_cmd)! else match (builder::build_command(root)) {
	case let s: str =>
		yield s;
	case void =>
		yield strings::dup("")!;
	};
	defer free(cmd);
	if (len(cmd) == 0) {
		say(a, "No build command found; set `build` in the config");
		return;
	};
	if (builder::needs_trust(cmd) && !is_trusted(a)) {
		build_ask(a, cmd);
		return;
	};
	build_begin(a, cmd, false);
	b.open = true;
};

fn is_trusted(a: *app) bool = trust::has(a.trusted, root_of(a));

// Build scripts, make, cargo and friends run code that came with the folder.
fn build_ask(a: *app, cmd: str) void = {
	const b = &a.bp;
	free(b.pending);
	free(b.ask);
	b.pending = strings::dup(cmd)!;
	b.ask = fmt::asprintf("Run `{}` from this folder?", cmd)!;
	// the dialog owns the list and frees it
	let items: []str = [];
	append(items, strings::dup("Trust this folder and run")!)!;
	append(items, strings::dup("Run once")!)!;
	append(items, strings::dup("Don't run")!)!;
	ui_open_list(&a.u, action::TRUST, b.ask,
		"Builds can run any code in the project. Trust only folders you know.", items);
};

// The answer to the question above: 0 trust and run, 1 run once, anything else drops it.
fn build_trust_pick(a: *app, at: size) void = {
	const b = &a.bp;
	ui_close_prompt(&a.u);
	if (len(b.pending) == 0) {
		return;
	};
	const cmd = b.pending;
	b.pending = "";
	defer free(cmd);
	if (at == 0) {
		const next = trust::add(a.trusted, root_of(a));
		free(a.trusted);
		a.trusted = next;
		session::trusted_save(a.trusted);
	};
	if (at <= 1) {
		build_begin(a, cmd, false);
		b.open = true;
	};
};

// After a save: a quiet check of the code, if the project has one for this file.
fn build_saved(a: *app, path: str) void = {
	const b = &a.bp;
	if (b.check_cmd == "off") {
		return;
	};
	// a build the user asked for is not worth interrupting
	if (b.has_run && b.run.running && !b.quiet) {
		return;
	};
	const root = root_of(a);
	if (len(root) == 0 || !strings::hasprefix(path, root)) {
		return;
	};
	let cmd = if (len(b.check_cmd) > 0) strings::dup(b.check_cmd)! else match (builder::check_command(root, path)) {
	case let s: str =>
		yield s;
	case void =>
		return;
	};
	defer free(cmd);
	if (builder::needs_trust(cmd) && !is_trusted(a)) {
		if (!b.warned) {
			b.warned = true;
			notice(a, 1, "build", "Check skipped", "This folder is not trusted yet. Run a build (Ctrl+Shift+B) to decide.", action::BUILD, false);
		};
		return;
	};
	build_begin(a, cmd, true);
};

fn build_stop(a: *app) void = {
	const b = &a.bp;
	if (b.has_run && b.run.running) {
		builder::stop(&b.run);
		b.took = sdl_get_ticks() - b.started;
		a.l.marks_dirty = true;
	};
};

// Splits the output into rows; only the tail is looked at again.
fn reindex(b: *bpanel) void = {
	let start = 0z;
	if (len(b.rows) > 0) {
		const last = b.rows[len(b.rows) - 1];
		match (last.tex) {
		case let t: *opaque =>
			sdl_destroy_texture(t);
		case null => void;
		};
		start = last.from;
		delete(b.rows[len(b.rows) - 1]);
	};
	const out = b.run.out;
	for (start < len(out)) {
		let end = start;
		for (end < len(out) && out[end] != '\n') {
			end += 1;
		};
		let sev = 0u8;
		match (strings::fromutf8(out[start..end])) {
		case let s: str =>
			sev = builder::severity(s);
		case => void;
		};
		// FIXME: a huge log keeps a row per line; a ring of the last few thousand would do
		append(b.rows, brow { from = start, to = end, sev = sev, tex = null, w = 0.0, h = 0.0 })!;
		start = end + 1;
	};
};

fn tally(b: *bpanel) void = {
	b.errors = 0;
	b.warns = 0;
	for (let d .. b.diags) {
		if (d.sev == 1) {
			b.errors += 1;
		} else if (d.sev == 2) {
			b.warns += 1;
		};
	};
};

// Once per frame. True while something is running and the loop should keep looking.
fn first_error(b: *bpanel) str = {
	for (let d .. b.diags) {
		if (d.sev == 1) {
			return d.msg;
		};
	};
	return "";
};

fn build_tick(a: *app) bool = {
	const b = &a.bp;
	const d = cur(a);

	if (b.has_run && b.run.running) {
		const was = len(b.run.out);
		const over = builder::poll(&b.run);
		if (len(b.run.out) != was) {
			reindex(b);
		};
		if (over && !b.run.running) {
			b.took = sdl_get_ticks() - b.started;
			builder::diags_free(b.diags);
			b.diags = builder::parse(b.run.out, root_of(a));
			tally(b);
			b.next = 0;
			free(b.mark_path);
			b.mark_path = strings::dup("")!;
			a.l.marks_dirty = true;
			if (b.quiet && b.errors > 0) {
				notice(a, 2, "build", "Check found problems", first_error(b), action::BUILD, false);
			};
			if (!b.quiet) {
				if (b.errors > 0) {
					say(a, "Build failed");
					notice(a, 2, "build", "Build failed", first_error(b), action::BUILD, true);
				} else if (b.run.code != 0) {
					say(a, "Build failed, see the output");
					notice(a, 2, "build", "Build failed", "See the build panel for the output", action::BUILD, true);
				} else {
					say(a, "Build finished");
					notice(a, 0, "build", "Build finished", "", action::BUILD, true);
				};
				// the first problem is what one wants to see, not the end of the log
				for (let i = 0z; i < len(b.rows); i += 1) {
					if (b.rows[i].sev == 1) {
						b.scroll = i: f32;
						b.stick = false;
						break;
					};
				};
			};
		};
	};

	// XXX: any edit drops the file's problems instead of moving them along with the text
	if (len(b.diags) > 0) {
		if (b.mark_path != d.path) {
			free(b.mark_path);
			b.mark_path = strings::dup(d.path)!;
			b.mark_serial = d.ed.last.serial;
		} else if (b.mark_serial != d.ed.last.serial) {
			let i = 0z;
			for (i < len(b.diags)) {
				if (b.diags[i].path == d.path) {
					builder::diag_finish(b.diags[i]);
					delete(b.diags[i]);
				} else {
					i += 1;
				};
			};
			tally(b);
			b.mark_serial = d.ed.last.serial;
			a.l.marks_dirty = true;
		};
	};

	if (!a.l.on && (a.l.marks_dirty || a.l.marks_path != d.path)) {
		lsp_marks(a);
	};
	return b.has_run && b.run.running;
};

// ---- problems in the editor ----

// Offset of a compiler position: columns count characters, a tab runs to the next multiple of 8.
// TODO: check what harec does with wide characters, only tabs and plain text are covered
fn problem_at(ed: *editor::editor, line: size, col: size) (size, size) = {
	const b = &ed.buf;
	const n = if (line == 0) 0z else line - 1;
	if (n >= buffer::line_count(b)) {
		const end = b.length;
		return (end, end);
	};
	const le = buffer::line_end(b, n);
	let off = buffer::line_start(b, n);
	let vis = 0z;
	for (off < le && vis + 1 < col) {
		const w = if (buffer::byte_at(b, off) == '\t') 8 - vis % 8 else 1z;
		vis += w;
		off = buffer::next_char(b, off);
	};
	// the compiler often points at the blank right before the name
	for (off < le && (buffer::byte_at(b, off) == ' ' || buffer::byte_at(b, off) == '\t')) {
		off = buffer::next_char(b, off);
	};
	let to = off;
	for (to < le) {
		const c = buffer::byte_at(b, to);
		const word = c == '_' || c >= 0x80 || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
		if (!word && to > off) {
			break;
		};
		to = buffer::next_char(b, to);
		if (!word) {
			break;
		};
	};
	return (off, to);
};

fn build_marks(a: *app, d: *doc) void = {
	for (let p .. a.bp.diags) {
		if (p.path != d.path || len(a.v.marks) >= 500) {
			continue;
		};
		const (from, to) = problem_at(&d.ed, p.line, p.col);
		append(a.v.marks, mark { from = from, to = to, sev = p.sev })!;
		if (p.sev == 1) {
			a.u.lsp_err += 1;
		};
		if (p.sev == 2) {
			a.u.lsp_warn += 1;
		};
	};
};

// Messages of the problems under pos, for the hover.
fn build_messages(a: *app, d: *doc, pos: size, out: *[]str) void = {
	let list = *out;
	defer *out = list;
	for (let p .. a.bp.diags) {
		if (p.path != d.path) {
			continue;
		};
		const (from, to) = problem_at(&d.ed, p.line, p.col);
		if (pos >= from && pos < to || (from == to && pos == from)) {
			append(list, p.msg)!;
		};
	};
};

fn goto_problem(a: *app, path: str, line: size, col: size) void = {
	if (path != cur(a).path) {
		if (!load_document(a, path)) {
			return;
		};
	};
	const d = cur(a);
	const (at, _) = problem_at(&d.ed, line, col);
	editor::set_cursor(&d.ed, at, false);
};

// F8 and Shift+F8.
fn build_next(a: *app, back: bool) void = {
	const b = &a.bp;
	if (len(b.diags) == 0) {
		say(a, "No problems");
		return;
	};
	if (b.next >= len(b.diags)) {
		b.next = 0;
	};
	const p = b.diags[b.next];
	goto_problem(a, p.path, p.line, p.col);
	if (back) {
		b.next = if (b.next == 0) len(b.diags) - 1 else b.next - 1;
	} else {
		b.next = (b.next + 1) % len(b.diags);
	};
};

// ---- layout ----

fn bpanel_toggle(a: *app) void = {
	const b = &a.bp;
	b.open = !b.open;
	if (b.open && !b.has_run && len(b.diags) == 0) {
		b.stick = true;
	};
};

fn bpanel_height(b: *bpanel, area_h: f32, dt: f32) f32 = {
	const goal = if (b.open) 1.0f32 else 0.0f32;
	b.k = anim::approach(b.k, goal, 18.0f32, dt, 0.004f32);
	b.area_h = area_h;
	if (b.k <= 0.0f32) {
		return 0.0f32;
	};
	return area_h * b.frac * b.k;
};

fn bpanel_busy(b: *bpanel) bool = (b.open && b.k < 1.0f32) || (!b.open && b.k > 0.0f32);

// ---- drawing ----

fn row_texture(b: *bpanel, ren: *opaque, font: *opaque, r: *brow) void = {
	if (r.tex != null || r.to <= r.from) {
		return;
	};
	let line: []u8 = [];
	defer free(line);
	let n = 0z;
	for (let i = r.from; i < r.to && n < 300; i += 1) {
		const c = b.run.out[i];
		if (c == '\t') {
			append(line, [' ', ' ', ' ', ' ']...)!;
		} else if (c != '\r') {
			append(line, c)!;
		};
		n += 1;
	};
	if (len(line) == 0) {
		return;
	};
	const s = match (strings::fromutf8(line)) {
	case let s: str =>
		yield s;
	case =>
		// not text; show the bytes that are
		for (let i = 0z; i < len(line); i += 1) {
			if (line[i] >= 0x80) {
				line[i] = '?';
			};
		};
		yield strings::fromutf8_unsafe(line);
	};
	const white = color { r = 255, g = 255, b = 255, a = 255 };
	const bytes = strings::toutf8(s);
	match (ttf_render_text_blended(font, &bytes[0]: *const c::char, len(bytes), white)) {
	case let surf: *opaque =>
		const tex = sdl_create_texture_from_surface(ren, surf);
		sdl_destroy_surface(surf);
		match (tex) {
		case let t: *opaque =>
			sdl_get_texture_size(t, &r.w, &r.h);
			r.tex = t;
		case null => void;
		};
	case null => void;
	};
};

fn status_line(b: *bpanel) (str, theme::rgb) = {
	const ok = theme::rgb { r = 0x98, g = 0xc3, b = 0x79 };
	if (!b.has_run) {
		return (strings::dup("Not built yet")!, theme::rgb { r = 0x9a, g = 0xa5, b = 0xb1 });
	};
	const what = if (b.quiet) "Check" else "Build";
	if (b.run.running) {
		const secs = (sdl_get_ticks() - b.started) / 1000;
		return (fmt::asprintf("{} running… {}s", what, secs)!, sev_color(3));
	};
	const took = fmt::asprintf("{}.{}s", b.took / 1000, (b.took % 1000) / 100)!;
	defer free(took);
	if (b.errors > 0 || b.warns > 0 || b.run.code != 0) {
		const bad = b.errors > 0 || b.run.code != 0;
		const col = if (bad) sev_color(1) else sev_color(2);
		if (b.errors == 0 && b.warns == 0) {
			return (fmt::asprintf("{} failed (exit {}) in {}", what, b.run.code, took)!, col);
		};
		return (fmt::asprintf("{}: {} {}, {} {} in {}", what, b.errors,
			if (b.errors == 1) "error" else "errors", b.warns,
			if (b.warns == 1) "warning" else "warnings", took)!, col);
	};
	return (fmt::asprintf("{} succeeded in {}", what, took)!, ok);
};

fn bpanel_draw(a: *app, full: *canvas, th: *theme::theme, area: layout, height: f32, below: f32) void = {
	const b = &a.bp;
	if (height < 2.0f32) {
		b.h = 0.0f32;
		return;
	};
	const ren = full.ren;
	const s = full.scale;
	const font = a.efont;
	if (b.font != (font: nullable *opaque)) {
		rows_clear(b);
		b.font = font;
		b.row_h = ttf_get_font_line_skip(font): f32 + 2.0f32 * s;
		if (b.has_run) {
			reindex(b);
		};
	};

	const x0 = area.x;
	const y0 = area.y + area.h - below - height;
	b.x = x0;
	b.y = y0;
	b.w = area.w;
	b.h = height;

	const bg = mix(th.bg, theme::rgb { r = 0, g = 0, b = 0 }, 0.2f32);
	fill(ren, x0, y0, area.w, height, bg, 0.97f32);
	const head = BP_HEAD * s;
	fill(ren, x0, y0, area.w, 1.0f32 * s, mix(th.bg, th.fg, 0.18f32), 1.0f32);
	fill(ren, x0, y0 + head - 1.0f32, area.w, 1.0f32, mix(bg, th.fg, 0.08f32), 1.0f32);
	const dim = mix(th.fg, th.bg, 0.4f32);
	const ty = y0 + (head - full.lh) / 2.0f32 + 1.0f32 * s;

	const (st, col) = status_line(b);
	defer free(st);
	const tw = draw_text(&a.u, full, st, x0 + BP_PAD * s, ty, col, 1.0f32);

	// buttons from the right: close, then Stop or Run
	let r = x0 + area.w - BP_PAD * s;
	const labels: [_]str = ["x", if (b.has_run && b.run.running) "Stop" else "Run", ""];
	for (let i = 0z; i < 2; i += 1) {
		const w = text_w(&a.u, full, labels[i]);
		r -= w;
		b.btn_x[i] = r;
		b.btn_w[i] = w;
		draw_text(&a.u, full, labels[i], r, ty, if (i == 0) dim else th.accent, 1.0f32);
		r -= 16.0f32 * s;
	};
	if (b.has_run) {
		const cx = x0 + BP_PAD * s + tw + 16.0f32 * s;
		const room = r - cx;
		if (room > 80.0f32 * s) {
			draw_text(&a.u, full, b.run.cmd, cx, ty, mix(th.fg, th.bg, 0.6f32), 1.0f32);
		};
	};

	// output
	const body_y = y0 + head + 2.0f32 * s;
	const body_h = height - head - 4.0f32 * s;
	const rows = if (body_h > b.row_h) (body_h / b.row_h): size else 1z;
	const last_top = if (len(b.rows) > rows) (len(b.rows) - rows): f32 else 0.0f32;
	if (b.stick || b.scroll > last_top) {
		b.scroll = last_top;
	};
	if (b.scroll >= last_top) {
		b.stick = true;
	};
	if (b.scroll < 0.0f32) {
		b.scroll = 0.0f32;
	};
	const clip = irect { x = x0: int, y = body_y: int, w = area.w: int, h = body_h: int };
	sdl_set_render_clip_rect(ren, &clip);
	const top = b.scroll: size;
	for (let i = top; i < len(b.rows) && i < top + rows + 1; i += 1) {
		const row = &b.rows[i];
		const y = body_y + ((i - top): f32) * b.row_h;
		if (row.sev > 0 && b.hover == (i: i64)) {
			fill(ren, x0, y, area.w, b.row_h, th.fg, 0.07f32);
		};
		row_texture(b, ren, font, row);
		match (row.tex) {
		case let t: *opaque =>
			const c = if (row.sev > 0) sev_color(row.sev) else mix(th.fg, bg, 0.2f32);
			sdl_set_texture_color_mod(t, c.r, c.g, c.b);
			sdl_set_texture_alpha_mod(t, 255u8);
			const dst = frect { x = x0 + BP_PAD * s, y = y + 1.0f32 * s, w = row.w, h = row.h };
			sdl_render_texture(ren, t, null, &dst);
		case null => void;
		};
	};
	sdl_set_render_clip_rect(ren, null);

	// scroll thumb
	if (len(b.rows) > rows) {
		const frac = (rows: f32) / (len(b.rows): f32);
		const th_h = if (body_h * frac < 20.0f32 * s) 20.0f32 * s else body_h * frac;
		const ty2 = body_y + (body_h - th_h) * (if (last_top > 0.0f32) b.scroll / last_top else 0.0f32);
		fill(ren, x0 + area.w - 6.0f32 * s, ty2, 3.0f32 * s, th_h, th.fg, 0.2f32);
	};
};

// ---- mouse ----

fn bpanel_row_at(b: *bpanel, y: f32, s: f32) i64 = {
	const body_y = b.y + BP_HEAD * s + 2.0f32 * s;
	if (y < body_y || b.row_h <= 0.0f32) {
		return -1;
	};
	const i = b.scroll: size + ((y - body_y) / b.row_h): size;
	if (i >= len(b.rows)) {
		return -1;
	};
	return i: i64;
};

// Mouse press inside the panel. True when the panel took it.
fn bpanel_down(a: *app, x: f32, y: f32) bool = {
	const b = &a.bp;
	if (!in_bpanel(b, x, y)) {
		return false;
	};
	const s = a.scale;
	if (y < b.y + 5.0f32 * s) {
		b.resizing = true;
		return true;
	};
	if (y < b.y + BP_HEAD * s) {
		if (x >= b.btn_x[0] - 6.0f32 * s && x < b.btn_x[0] + b.btn_w[0] + 6.0f32 * s) {
			b.open = false;
		} else if (x >= b.btn_x[1] - 6.0f32 * s && x < b.btn_x[1] + b.btn_w[1] + 6.0f32 * s) {
			if (b.has_run && b.run.running) {
				build_stop(a);
			} else {
				build_run(a);
			};
		};
		return true;
	};
	const i = bpanel_row_at(b, y, s);
	if (i >= 0 && b.rows[i].sev > 0) {
		const row = b.rows[i];
		match (strings::fromutf8(b.run.out[row.from..row.to])) {
		case let line: str =>
			match (builder::locate(line)) {
			case let sp: builder::spot =>
				const path = builder::absolute(root_of(a), sp.path);
				defer free(path);
				goto_problem(a, path, sp.line, sp.col);
			case void => void;
			};
		case => void;
		};
	};
	return true;
};

fn bpanel_move(a: *app, x: f32, y: f32) void = {
	const b = &a.bp;
	if (b.resizing) {
		const bottom = b.y + b.h;
		const f = (bottom - y) / b.area_h;
		b.frac = if (f < BP_MIN_FRAC) BP_MIN_FRAC else if (f > BP_MAX_FRAC) BP_MAX_FRAC else f;
		return;
	};
	b.hover = if (in_bpanel(b, x, y)) bpanel_row_at(b, y, a.scale) else -1;
};

fn bpanel_wheel(b: *bpanel, dy: f32) void = {
	b.scroll -= dy * 3.0f32;
	if (b.scroll < 0.0f32) {
		b.scroll = 0.0f32;
	};
	b.stick = false;
};
