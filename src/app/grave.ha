// The graveyard in the editor: noticing a rollback, asking why, and showing it again later.

use buffer;
use editor;
use fmt;
use graph;
use graveyard;
use session;
use strings;
use theme;
use time;
use types::c;

// Undo is over when nothing follows it for this long.
def ROLL_QUIET_MS: u64 = 1500;
def ROLL_MAX: size = 1024 * 1024;

type fnspan = struct {
	name: str,
	from: size,
	to: size,
};

type grave = struct {
	list: []graveyard::attempt,
	// The project the list was loaded for.
	root: str,
	loaded: bool,

	// A run of undos: the text before the first one.
	roll_on: bool,
	roll_card: bool,
	roll_path: str,
	roll_before: []u8,
	roll_serial: u64,
	roll_at: u64,

	// Waiting for the reason.
	offer: bool,
	opath: str,
	oname: str,
	ocode: str,
	title: str,

	// Functions of the file under the cursor.
	fpath: str,
	fserial: u64,
	flen: size,
	fns: []fnspan,

	open: bool,
	ppath: str,
	pname: str,
	k: size,
	scroll: size,
	forget_armed: bool,
	px: f32,
	py: f32,
	pw: f32,
	ph: f32,
};

fn grave_new() grave = grave {
	list = [],
	root = "",
	loaded = false,
	roll_on = false,
	roll_card = false,
	roll_path = "",
	roll_before = [],
	roll_serial = 0,
	roll_at = 0,
	offer = false,
	opath = "",
	oname = "",
	ocode = "",
	title = "",
	fpath = "",
	fserial = 0,
	flen = 0,
	fns = [],
	open = false,
	ppath = "",
	pname = "",
	k = 0,
	scroll = 0,
	forget_armed = false,
	px = 0.0, py = 0.0, pw = 0.0, ph = 0.0,
};

fn fns_clear(g: *grave) void = {
	for (let i = 0z; i < len(g.fns); i += 1) {
		free(g.fns[i].name);
	};
	delete(g.fns[..]);
};

fn grave_finish(g: *grave) void = {
	graveyard::finish(&g.list);
	free(g.root);
	free(g.roll_path);
	free(g.roll_before);
	free(g.opath);
	free(g.oname);
	free(g.ocode);
	free(g.title);
	free(g.fpath);
	fns_clear(g);
	free(g.fns);
	free(g.ppath);
	free(g.pname);
};

fn keep(dst: *str, v: str) void = {
	const s = strings::dup(v)!;
	free(*dst);
	*dst = s;
};

fn grave_sync(a: *app) void = {
	const g = &a.grave;
	if (g.loaded && g.root == a.root) {
		return;
	};
	keep(&g.root, a.root);
	g.loaded = true;
	g.open = false;
	g.offer = false;
	graveyard::finish(&g.list);
	if (len(a.root) == 0) {
		return;
	};
	const text = session::graveyard(a.root);
	defer free(text);
	g.list = graveyard::parse(text);
};

fn grave_save(a: *app) void = {
	if (len(a.root) == 0) {
		return;
	};
	const text = graveyard::render(a.grave.list);
	defer free(text);
	session::graveyard_save(a.root, text);
};

// The path as the records keep it, without a copy.
fn grave_rel(a: *app, path: str) str = {
	if (len(a.root) > 0 && strings::hasprefix(path, a.root)) {
		const rest = strings::trimprefix(path, a.root);
		if (strings::hasprefix(rest, "/")) {
			return strings::trimprefix(rest, "/");
		};
	};
	return path;
};

fn grave_count(a: *app, path: str, name: str) size = {
	if (len(a.grave.list) == 0) {
		return 0;
	};
	return graveyard::count(a.grave.list, grave_rel(a, path), name);
};

// The editor that holds path now: the open card or a tab.
fn grave_editor(a: *app, path: str, card: bool) (*editor::editor | void) = {
	if (card) {
		if (a.gv.editing && a.gv.edit_path == path) {
			return &a.gv.ed;
		};
		return;
	};
	const i = find_doc(a, path);
	if (i < len(a.docs)) {
		return &a.docs[i].ed;
	};
};

// Call before an undo or redo of ted(a).
fn roll_begin(a: *app) void = {
	const g = &a.grave;
	const card = a.gv.active && a.gv.editing;
	const path = if (card) a.gv.edit_path else cur(a).path;
	const ed = ted(a);
	if (g.roll_on && g.roll_path == path && g.roll_card == card && ed.last.serial == g.roll_serial) {
		return;
	};
	roll_end(a);
	if (len(path) == 0 || ed.buf.length > ROLL_MAX) {
		return;
	};
	keep(&g.roll_path, path);
	free(g.roll_before);
	g.roll_before = buffer::to_bytes(&ed.buf);
	g.roll_card = card;
	g.roll_on = true;
	g.roll_serial = ed.last.serial;
	g.roll_at = sdl_get_ticks();
};

// Call after it.
fn roll_step(a: *app) void = {
	a.grave.roll_serial = ted(a).last.serial;
	a.grave.roll_at = sdl_get_ticks();
};

fn roll_end(a: *app) void = {
	const g = &a.grave;
	if (!g.roll_on) {
		return;
	};
	g.roll_on = false;
	const ed = match (grave_editor(a, g.roll_path, g.roll_card)) {
	case let e: *editor::editor =>
		yield e;
	case void =>
		return;
	};
	const after = buffer::to_bytes(&ed.buf);
	defer free(after);
	grave_compare(a, g.roll_path, g.roll_before, after);
};

// The run ends with the next edit or after a quiet moment. False while nothing is pending.
fn roll_tick(a: *app) bool = {
	const g = &a.grave;
	if (!g.roll_on) {
		return false;
	};
	const ed = match (grave_editor(a, g.roll_path, g.roll_card)) {
	case let e: *editor::editor =>
		yield e;
	case void =>
		g.roll_on = false;
		return false;
	};
	if (ed.last.serial != g.roll_serial || sdl_get_ticks() - g.roll_at >= ROLL_QUIET_MS) {
		roll_end(a);
	};
	return g.roll_on;
};

fn drop_offer_card(a: *app) void = {
	for (let i = len(a.u.cards); i > 0; i -= 1) {
		if (a.u.cards[i - 1].go == action::GRAVE_NOTE) {
			popup_close(&a.u, i - 1);
		};
	};
};

// Offers to write down a rollback that threw real code away.
fn grave_compare(a: *app, path: str, before: []u8, after: []u8) void = {
	grave_sync(a);
	if (len(a.root) == 0) {
		return;
	};
	let l = match (graveyard::find_lost(path, before, after)) {
	case let l: graveyard::lost =>
		yield l;
	case void =>
		return;
	};
	defer graveyard::lost_finish(&l);
	const g = &a.grave;
	keep(&g.opath, grave_rel(a, path));
	keep(&g.oname, l.name);
	keep(&g.ocode, l.code);
	g.offer = true;
	drop_offer_card(a);
	const title = fmt::asprintf("Rolled back: {}", l.name)!;
	defer free(title);
	ui_notify(&a.u, 1, "graveyard", title, "Click to note why it did not work, or close to skip",
		action::GRAVE_NOTE, true, true);
};

fn grave_ask(a: *app) void = {
	const g = &a.grave;
	if (!g.offer) {
		say(a, "Nothing to note");
		return;
	};
	drop_offer_card(a);
	free(g.title);
	g.title = fmt::asprintf("{}: why didn't it work?", g.oname)!;
	ui_open_prompt(&a.u, action::GRAVE_NOTE, g.title, "Enter keeps it (empty is fine), Esc skips", "");
};

fn grave_keep(a: *app, reason: str) void = {
	const g = &a.grave;
	if (!g.offer) {
		return;
	};
	g.offer = false;
	const now = time::now(time::clock::REALTIME).sec;
	graveyard::add(&g.list, now, g.opath, g.oname, strings::trim(reason), g.ocode);
	grave_save(a);
	say(a, "Noted");
};

// For code removed by hand: the selection becomes the record.
fn grave_add_selection(a: *app) void = {
	grave_sync(a);
	const card = a.gv.active && a.gv.editing;
	const path = if (card) a.gv.edit_path else cur(a).path;
	const ed = ted(a);
	if (len(a.root) == 0 || len(path) == 0) {
		say(a, "Open a folder first");
		return;
	};
	if (!editor::has_selection(ed)) {
		say(a, "Select the code first");
		return;
	};
	const (lo, _) = editor::selection(ed);
	const text = buffer::to_bytes(&ed.buf);
	defer free(text);
	let gr = graph::new();
	defer graph::finish(&gr);
	graph::add_file(&gr, path, text);
	let name = "";
	for (let i = 0z; i < len(gr.nodes); i += 1) {
		const n = &gr.nodes[i];
		// later nodes start deeper inside
		if (n.kind == graph::nkind::FN && n.start <= lo && lo <= n.end) {
			name = n.name;
		};
	};
	if (len(name) == 0) {
		say(a, "The selection is not inside a function");
		return;
	};
	const picked = editor::selected_text(ed);
	defer free(picked);
	const g = &a.grave;
	keep(&g.opath, grave_rel(a, path));
	keep(&g.oname, name);
	free(g.ocode);
	g.ocode = graveyard::clip(picked);
	g.offer = true;
	grave_ask(a);
};

// The function the user is working on: (absolute path, name).
fn grave_focus(a: *app) ((str, str) | void) = {
	const gv = &a.gv;
	if (gv.active) {
		if (gv.editing) {
			return (gv.edit_path, gv.edit_name);
		};
		if (gv.has_sel && gv.sel < len(gv.g.nodes)) {
			const n = &gv.g.nodes[gv.sel];
			return (gv.g.files[n.file].path, n.name);
		};
		return;
	};
	const d = cur(a);
	if (len(d.path) == 0 || d.pic != null || d.ed.buf.length > ROLL_MAX) {
		return;
	};
	// parse only files that have something buried
	const rel = grave_rel(a, d.path);
	let any = false;
	for (let i = 0z; i < len(a.grave.list); i += 1) {
		if (a.grave.list[i].path == rel) {
			any = true;
			break;
		};
	};
	if (!any) {
		return;
	};
	const g = &a.grave;
	if (g.fpath != d.path || g.fserial != d.ed.last.serial || g.flen != d.ed.buf.length) {
		keep(&g.fpath, d.path);
		g.fserial = d.ed.last.serial;
		g.flen = d.ed.buf.length;
		fns_clear(g);
		const text = buffer::to_bytes(&d.ed.buf);
		defer free(text);
		let gr = graph::new();
		defer graph::finish(&gr);
		graph::add_file(&gr, d.path, text);
		for (let i = 0z; i < len(gr.nodes); i += 1) {
			const n = &gr.nodes[i];
			if (n.kind == graph::nkind::FN) {
				append(g.fns, fnspan { name = strings::dup(n.name)!, from = n.line, to = n.end_line })!;
			};
		};
	};
	const line = buffer::line_of(&d.ed.buf, d.ed.cur);
	let name = "";
	for (let i = 0z; i < len(g.fns); i += 1) {
		if (g.fns[i].from <= line && line <= g.fns[i].to) {
			name = g.fns[i].name;
		};
	};
	if (len(name) > 0) {
		return (d.path, name);
	};
};

fn grave_current(a: *app) (size | void) = graveyard::pick(a.grave.list, a.grave.ppath, a.grave.pname, a.grave.k);

fn grave_action(a: *app, act: action) void = {
	const g = &a.grave;
	if (act != action::GRAVE_FORGET) {
		g.forget_armed = false;
	};
	switch (act) {
	case action::GRAVE_OPEN =>
		match (grave_focus(a)) {
		case let f: (str, str) =>
			keep(&g.ppath, grave_rel(a, f.0));
			keep(&g.pname, f.1);
			g.k = 0;
			g.scroll = 0;
			g.open = true;
		case void => void;
		};
	case action::GRAVE_CLOSE =>
		g.open = false;
	case action::GRAVE_OLDER =>
		if (g.k + 1 < graveyard::count(g.list, g.ppath, g.pname)) {
			g.k += 1;
			g.scroll = 0;
		};
	case action::GRAVE_NEWER =>
		if (g.k > 0) {
			g.k -= 1;
			g.scroll = 0;
		};
	case action::GRAVE_COPY =>
		match (grave_current(a)) {
		case let i: size =>
			const text = cstr(g.list[i].code);
			defer free(text);
			sdl_set_clipboard_text(&text[0]: *const c::char);
			say(a, "Copied");
		case void => void;
		};
	case action::GRAVE_FORGET =>
		if (!g.forget_armed) {
			g.forget_armed = true;
			say(a, "Press Forget again to drop this record");
			return;
		};
		g.forget_armed = false;
		match (grave_current(a)) {
		case let i: size =>
			graveyard::remove(&g.list, i);
			grave_save(a);
		case void => void;
		};
		const left = graveyard::count(g.list, g.ppath, g.pname);
		if (left == 0) {
			g.open = false;
		} else if (g.k >= left) {
			g.k = left - 1;
		};
	case => void;
	};
};

// The wheel over the panel scrolls the old code.
fn grave_wheel(a: *app, dy: f32) bool = {
	const g = &a.grave;
	const x = a.u.mx;
	const y = a.u.my;
	if (!g.open || x < g.px || x > g.px + g.pw || y < g.py || y > g.py + g.ph) {
		return false;
	};
	if (dy > 0.0f32) {
		g.scroll = if (g.scroll > 3) g.scroll - 3 else 0z;
	} else if (dy < 0.0f32) {
		g.scroll += 3;
	};
	return true;
};

// Tabs as spaces, cut to the width; owned by the caller.
fn fit_line(line: str, cols: size) str = {
	let out: []u8 = [];
	let n = 0z;
	const b = strings::toutf8(line);
	for (let i = 0z; i < len(b); i += 1) {
		const c = b[i];
		if (c & 0xc0 != 0x80) {
			if (n >= cols) {
				break;
			};
			n += 1;
		};
		if (c == '\t') {
			append(out, strings::toutf8("    ")...)!;
			n += 3;
		} else if (c != '\r') {
			append(out, c)!;
		};
	};
	return strings::fromutf8_unsafe(out);
};

fn age(at: i64) str = {
	const s = time::now(time::clock::REALTIME).sec - at;
	if (s < 3600) {
		return strings::dup("just now")!;
	};
	if (s < 86400) {
		return fmt::asprintf("{} h ago", s / 3600)!;
	};
	return fmt::asprintf("{} d ago", s / 86400)!;
};

fn grave_button(a: *app, cv: *canvas, th: *theme::theme, act: action, label: str, x: f32, y: f32) f32 = {
	const u = &a.u;
	const s = cv.scale;
	const w = text_w(u, cv, label) + 20.0f32 * s;
	const h = cv.lh + 8.0f32 * s;
	const hot = over(u, x, y, w, h);
	rrect(u, cv.ren, x, y, w, h, 7.0f32 * s, panel_color(th, if (hot) 0.28f32 else 0.2f32), 1.0f32);
	draw_text(u, cv, label, x + 10.0f32 * s, y + 4.0f32 * s, th.fg, 1.0f32);
	add_hit(u, act, 0, x, y, w, h);
	return x + w + 8.0f32 * s;
};

// The chip next to a function that has been tried before, and the panel behind it.
fn grave_draw(a: *app, cv: *canvas, th: *theme::theme) void = {
	grave_sync(a);
	const g = &a.grave;
	const u = &a.u;
	if (u.menu != action::NONE || ui_modal(u) || len(g.list) == 0) {
		return;
	};
	const focus = match (grave_focus(a)) {
	case let f: (str, str) =>
		yield f;
	case void =>
		g.open = false;
		return;
	};
	const rel = grave_rel(a, focus.0);
	if (g.open && (g.ppath != rel || g.pname != focus.1)) {
		g.open = false;
	};
	const n = graveyard::count(g.list, rel, focus.1);
	if (n == 0) {
		g.open = false;
		return;
	};

	const s = cv.scale;
	let ax = a.ecv.ox;
	let ay = a.ecv.oy;
	let aw = a.ecv.w - bars_w(&a.v, &a.ecv);
	let ah = a.ecv.h;
	if (a.gv.active) {
		ax = a.gv.ax;
		ay = a.gv.ay + 48.0f32 * s;
		aw = a.gv.aw;
		ah = a.gv.ah - 48.0f32 * s;
	};

	if (!g.open) {
		const first = match (graveyard::pick(g.list, rel, focus.1, 0)) {
		case let i: size =>
			yield g.list[i].reason;
		case void =>
			yield "";
		};
		const why = fit_line(first, 40);
		defer free(why);
		const times = if (n > 1) fmt::asprintf(" ({}x)", n)! else strings::dup("")!;
		defer free(times);
		const label = if (len(why) > 0) fmt::asprintf("Tried before{}: {}", times, why)!
			else fmt::asprintf("Tried before{}", times)!;
		defer free(label);
		const w = text_w(u, cv, label) + 24.0f32 * s;
		const h = cv.lh + 8.0f32 * s;
		const x = ax + aw - w - 10.0f32 * s;
		const y = ay + 6.0f32 * s;
		rrect(u, cv.ren, x - 1.0f32, y - 1.0f32, w + 2.0f32, h + 2.0f32, 9.0f32 * s, th.accent, 0.7f32);
		rrect(u, cv.ren, x, y, w, h, 8.0f32 * s, panel_color(th, 0.14f32), 1.0f32);
		draw_text(u, cv, label, x + 12.0f32 * s, y + 4.0f32 * s, th.fg, 1.0f32);
		add_hit(u, action::GRAVE_OPEN, 0, x, y, w, h);
		return;
	};

	const i = match (grave_current(a)) {
	case let i: size =>
		yield i;
	case void =>
		g.open = false;
		return;
	};
	const rec = &g.list[i];
	let w = 640.0f32 * s;
	if (w > aw - 20.0f32 * s) {
		w = aw - 20.0f32 * s;
	};
	const x = ax + aw - w - 10.0f32 * s;
	const y = ay + 6.0f32 * s;
	const h = ah - 12.0f32 * s;
	g.px = x;
	g.py = y;
	g.pw = w;
	g.ph = h;
	rrect(u, cv.ren, x - 1.0f32, y - 1.0f32, w + 2.0f32, h + 2.0f32, 12.0f32 * s, th.accent, 0.6f32);
	rrect(u, cv.ren, x, y, w, h, 12.0f32 * s, panel_color(th, 0.1f32), 0.99f32);
	add_hit(u, action::GRAVE_BODY, 0, x, y, w, h);

	const pad = 14.0f32 * s;
	const cw = text_w(u, cv, "0");
	const cols = if (cw > 0.0f32) ((w - 2.0f32 * pad) / cw): size else 40z;
	const dim = mix(th.fg, th.bg, 0.4f32);
	let ty = y + 10.0f32 * s;
	const head = fmt::asprintf("Tried before: {}", g.pname)!;
	defer free(head);
	const headf = fit_line(head, cols);
	defer free(headf);
	draw_text(u, cv, headf, x + pad, ty, th.accent, 1.0f32);
	ty += cv.lh;
	const when = age(rec.at);
	defer free(when);
	const sub = fmt::asprintf("{}  ·  {} of {}", when, g.k + 1, n)!;
	defer free(sub);
	draw_text(u, cv, sub, x + pad, ty, dim, 1.0f32);
	ty += cv.lh;
	const why = fit_line(if (len(rec.reason) > 0) rec.reason else "no reason written", cols);
	defer free(why);
	draw_text(u, cv, why, x + pad, ty, if (len(rec.reason) > 0) th.fg else dim, 1.0f32);
	ty += cv.lh + 6.0f32 * s;
	fill(cv.ren, x + pad, ty, w - 2.0f32 * pad, 1.0f32, dim, 0.5f32);
	ty += 6.0f32 * s;

	const by = y + h - cv.lh - 18.0f32 * s;
	const room = ((by - 6.0f32 * s - ty) / cv.lh): size;
	let total = 1z;
	for (let c .. strings::toutf8(rec.code)) {
		if (c == '\n') {
			total += 1;
		};
	};
	if (g.scroll + room > total) {
		g.scroll = if (total > room) total - room else 0z;
	};
	let rest = rec.code;
	let row = 0z;
	for (len(rest) > 0 && row < g.scroll + room) {
		const (line, tail) = strings::cut(rest, "\n");
		rest = tail;
		if (row >= g.scroll) {
			const shown = fit_line(line, cols);
			defer free(shown);
			draw_text(u, cv, shown, x + pad, ty + ((row - g.scroll): f32) * cv.lh, th.fg, 0.92f32);
		};
		row += 1;
	};

	let bx = x + pad;
	if (n > 1) {
		bx = grave_button(a, cv, th, action::GRAVE_OLDER, "Older", bx, by);
		bx = grave_button(a, cv, th, action::GRAVE_NEWER, "Newer", bx, by);
	};
	bx = grave_button(a, cv, th, action::GRAVE_COPY, "Copy", bx, by);
	bx = grave_button(a, cv, th, action::GRAVE_FORGET, "Forget", bx, by);
	grave_button(a, cv, th, action::GRAVE_CLOSE, "Close", bx, by);
};
