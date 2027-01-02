// Notifications: a log of what happened, the bell that opens it, and cards in the corner.

use anim;
use fmt;
use math;
use strings;
use session;
use theme;

def NOTE_MAX: size = 200;
def CARD_MAX: size = 3;
def CARD_W: f32 = 360.0f32;
def NOTE_W: f32 = 440.0f32;

type note = struct {
	// 0 info, 1 warning, 2 error
	level: u8,
	src: str,
	title: str,
	body: str,
	at: u64,
	seen: bool,
	// new when the bell was opened
	fresh: bool,
	// stays through Clear; always above the rest
	pinned: bool,
	go: action,
};

type popup = struct {
	level: u8,
	title: str,
	body: str,
	go: action,
	// seconds left, or a negative number to stay until closed
	left: f32,
	// slide-in, 0 .. 1
	k: f32,
	closing: bool,
};

fn level_color(level: u8) theme::rgb = switch (level) {
case 2 => yield sev_color(1);
case 1 => yield sev_color(2);
case => yield sev_color(3);
};

fn note_free(n: *note) void = {
	free(n.title);
	free(n.body);
};

fn popup_free(c: *popup) void = {
	free(c.title);
	free(c.body);
};

fn notes_finish(u: *ui) void = {
	for (let i = 0z; i < len(u.notes); i += 1) {
		note_free(&u.notes[i]);
	};
	free(u.notes);
	for (let i = 0z; i < len(u.cards); i += 1) {
		popup_free(&u.cards[i]);
	};
	free(u.cards);
};

fn notes_unread(u: *ui) size = {
	let n = 0z;
	for (let x .. u.notes) {
		if (!x.seen) {
			n += 1;
		};
	};
	return n;
};

// Adds to the log (newest first). With pop set it also slides in as a card; sticky cards stay
// until closed.
fn notes_pinned(u: *ui) size = {
	let n = 0z;
	for (let x .. u.notes) {
		if (x.pinned) {
			n += 1;
		};
	};
	return n;
};

// A pinned entry sits above everything else and survives Clear.
fn ui_pin(u: *ui, level: u8, src: str, title: str, body: str, seen: bool) void = {
	insert(u.notes[notes_pinned(u)], note {
		level = level, src = src, title = strings::dup(title)!, body = strings::dup(body)!,
		at = sdl_get_ticks(), seen = seen, fresh = false, pinned = true, go = action::NONE,
	})!;
};

fn ui_unpin_all(u: *ui) void = {
	let i = 0z;
	for (i < len(u.notes)) {
		if (u.notes[i].pinned) {
			note_free(&u.notes[i]);
			delete(u.notes[i]);
		} else {
			i += 1;
		};
	};
};

fn ui_notify(u: *ui, level: u8, src: str, title: str, body: str, go: action, pop: bool, sticky: bool) void = {
	// the bell is open: the entry is seen right away
	const open = u.menu == action::NOTICES;
	insert(u.notes[notes_pinned(u)], note {
		level = level, src = src, title = strings::dup(title)!, body = strings::dup(body)!,
		at = sdl_get_ticks(), seen = open, fresh = open, pinned = false, go = go,
	})!;
	for (len(u.notes) > NOTE_MAX && !u.notes[len(u.notes) - 1].pinned) {
		note_free(&u.notes[len(u.notes) - 1]);
		delete(u.notes[len(u.notes) - 1]);
	};
	if (pop) {
		popup_add(u, level, title, body, go, sticky);
	};
};

fn popup_add(u: *ui, level: u8, title: str, body: str, go: action, sticky: bool) void = {
	if (len(u.cards) >= CARD_MAX) {
		popup_free(&u.cards[0]);
		delete(u.cards[0]);
	};
	const secs = if (sticky) -1.0f32 else if (level == 2) 10.0f32 else if (level == 1) 8.0f32 else 6.0f32;
	append(u.cards, popup {
		level = level, title = strings::dup(title)!, body = strings::dup(body)!,
		go = go, left = secs, k = 0.0f32, closing = false,
	})!;
};

fn ui_notes_clear(u: *ui) void = {
	let i = 0z;
	for (i < len(u.notes)) {
		if (u.notes[i].pinned) {
			i += 1;
			continue;
		};
		note_free(&u.notes[i]);
		delete(u.notes[i]);
	};
	u.note_scroll = 0.0f32;
};

// Called when the bell opens: everything counts as seen, the new ones stay marked until it closes.
fn notes_open(u: *ui) void = {
	for (let i = 0z; i < len(u.notes); i += 1) {
		u.notes[i].fresh = !u.notes[i].seen;
		u.notes[i].seen = true;
	};
	u.note_scroll = 0.0f32;
};

// Per frame: timers and slide animation of the cards.
fn cards_step(u: *ui, dt: f32) void = {
	let i = 0z;
	for (i < len(u.cards)) {
		const c = &u.cards[i];
		const hot = c.k > 0.5f32 && !c.closing && popup_hover(u, i);
		if (c.left > 0.0f32 && !hot) {
			c.left -= dt;
			if (c.left <= 0.0f32) {
				c.closing = true;
			};
		};
		const goal = if (c.closing) 0.0f32 else 1.0f32;
		c.k = anim::approach(c.k, goal, 14.0f32, dt, 0.01f32);
		if (c.k != goal) {
			u.busy = true;
		};
		if (c.closing && c.k <= 0.0f32) {
			popup_free(c);
			delete(u.cards[i]);
			continue;
		};
		if (c.left > 0.0f32) {
			u.busy = true;
		};
		i += 1;
	};
};

fn popup_hover(u: *ui, i: size) bool = {
	for (let h .. u.hits) {
		if ((h.act == action::CARD_OPEN || h.act == action::CARD_CLOSE) && h.arg == i && inside(u.mx, u.my, &h)) {
			return true;
		};
	};
	return false;
};

fn popup_close(u: *ui, i: size) void = {
	if (i < len(u.cards)) {
		u.cards[i].closing = true;
		u.cards[i].left = 0.0f32;
	};
};

// ---- text ----

// Breaks text into lines no wider than maxw; at most max of them. False when text was cut.
fn wrap_text(u: *ui, cv: *canvas, text: str, maxw: f32, max: size, out: *[]str) bool = {
	let lines = *out;
	defer *out = lines;
	let rest = text;
	for (len(rest) > 0) {
		const (para, tail) = strings::cut(rest, "\n");
		rest = tail;
		const b = strings::toutf8(para);
		let ls = 0z;
		let ws = 0z;
		for (let i = 0z; i <= len(b); i += 1) {
			if (i < len(b) && b[i] != ' ') {
				continue;
			};
			const cand = strings::fromutf8_unsafe(b[ls..i]);
			if (text_w(u, cv, cand) > maxw && ws > ls) {
				if (len(lines) >= max) {
					return false;
				};
				append(lines, strings::fromutf8_unsafe(b[ls..ws - 1]))!;
				ls = ws;
			};
			ws = i + 1;
		};
		if (len(lines) >= max) {
			return false;
		};
		append(lines, strings::fromutf8_unsafe(b[ls..]))!;
	};
	return true;
};

fn age_text(ms: u64) str = {
	const s = ms / 1000;
	if (s < 10) {
		return strings::dup("now")!;
	};
	if (s < 60) {
		return fmt::asprintf("{}s ago", s)!;
	};
	if (s < 3600) {
		return fmt::asprintf("{} min ago", s / 60)!;
	};
	return fmt::asprintf("{} h ago", s / 3600)!;
};

// ---- the bell ----

fn fan(ren: *opaque, pts: []f32, col: theme::rgb, a: f32) void = {
	// pts: x, y pairs around a center that is the first pair
	const n = len(pts) / 2;
	let verts: []vertex = [];
	defer free(verts);
	let idx: []int = [];
	defer free(idx);
	const r = (col.r: f32) / 255.0f32;
	const g = (col.g: f32) / 255.0f32;
	const b = (col.b: f32) / 255.0f32;
	for (let i = 0z; i < n; i += 1) {
		append(verts, vertex { x = pts[2 * i], y = pts[2 * i + 1], r = r, g = g, b = b, a = a, tu = 0.0f32, tv = 0.0f32 })!;
	};
	for (let i = 1z; i + 1 < n; i += 1) {
		append(idx, [0, i: int, (i + 1): int]...)!;
	};
	append(idx, [0, (n - 1): int, 1]...)!;
	sdl_render_geometry(ren, null, &verts[0], n: int, &idx[0], len(idx): int);
};

// A bell about sz tall, its top left at (x, y).
fn draw_bell_icon(ren: *opaque, x: f32, y: f32, sz: f32, col: theme::rgb, a: f32) void = {
	const cx = x + sz / 2.0f32;
	let pts: []f32 = [];
	defer free(pts);
	append(pts, [cx, y + sz * 0.5f32]...)!;
	// dome, left to right over the top
	for (let i = 0z; i <= 12; i += 1) {
		const t = (i: f64) / 12.0f64 * math::PI;
		append(pts, [cx - (math::cosf64(t): f32) * sz * 0.34f32, y + sz * 0.62f32 - (math::sinf64(t): f32) * sz * 0.5f32]...)!;
	};
	// flared rim, right then left
	append(pts, [cx + sz * 0.5f32, y + sz * 0.78f32, cx - sz * 0.5f32, y + sz * 0.78f32]...)!;
	fan(ren, pts, col, a);
	let clap: []f32 = [];
	defer free(clap);
	append(clap, [cx, y + sz * 0.86f32]...)!;
	for (let i = 0z; i <= 8; i += 1) {
		const t = (i: f64) / 8.0f64 * math::PI;
		append(clap, [cx + (math::cosf64(t): f32) * sz * 0.14f32, y + sz * 0.86f32 + (math::sinf64(t): f32) * sz * 0.14f32]...)!;
	};
	fan(ren, clap, col, a);
};

// Right end of the toolbar: the bell and the count of what was not read. Returns its width.
fn draw_bell(u: *ui, cv: *canvas, th: *theme::theme, right: f32, y: f32, h: f32) f32 = {
	const s = cv.scale;
	const unread = notes_unread(u);
	const open = u.menu == action::NOTICES;
	const count = if (unread > 0) fmt::asprintf("{}", if (unread > 99) 99z else unread)! else strings::dup("")!;
	defer free(count);
	const cw = if (unread > 0) text_w(u, cv, count) + 4.0f32 * s else 0.0f32;
	const icon = 18.0f32 * s;
	const w = icon + cw + 24.0f32 * s;
	const x = right - w;
	const k = hover_k(u, action::NOTICES, over(u, x, y, w, h));
	if (k > 0.01f32) {
		fill(cv.ren, x, y, w, h, th.fg, 0.07f32 * k);
	};
	if (open) {
		fill(cv.ren, x + 4.0f32 * s, y + h - 2.0f32 * s, w - 8.0f32 * s, 2.0f32 * s, th.accent, 1.0f32);
	};
	const col = if (unread > 0 || open) th.accent else th.fg;
	draw_bell_icon(cv.ren, x + 12.0f32 * s, y + (h - icon) / 2.0f32, icon, col, if (unread > 0 || open) 1.0f32 else 0.8f32);
	if (unread > 0) {
		draw_text(u, cv, count, x + 12.0f32 * s + icon + 4.0f32 * s, y + (h - cv.lh) / 2.0f32, th.accent, 1.0f32);
	};
	add_hit(u, action::NOTICES, 0, x, y, w, h);
	return w;
};

// ---- the list under the bell ----

fn draw_notices(u: *ui, cv: *canvas, th: *theme::theme) void = {
	if (u.menu != action::NOTICES) {
		return;
	};
	const s = cv.scale;
	const ren = cv.ren;
	// a click outside closes it
	add_hit(u, action::DISMISS, 0, 0.0, 0.0, cv.w, cv.h);

	const w = if (NOTE_W * s > cv.w - 16.0f32 * s) cv.w - 16.0f32 * s else NOTE_W * s;
	const x = cv.w - w - 8.0f32 * s;
	const top = TOOLBAR_H * s;
	const head = 34.0f32 * s;
	const row_h = cv.lh * 3.0f32 + 16.0f32 * s;
	const max_h = (cv.h - top - STATUS_H * s) * 0.7f32;
	let h = head + (if (len(u.notes) == 0) 56.0f32 * s else (len(u.notes): f32) * row_h);
	if (h > max_h) {
		h = max_h;
	};

	if (th.retro) {
		fill(ren, x - 1.0f32, top - 1.0f32, w + 2.0f32, h + 2.0f32, edge(th), 1.0f32);
		fill(ren, x, top, w, h, mix(th.bg, WHITE, if (is_light(th)) 0.8f32 else 0.06f32), 1.0f32);
	} else {
		fill(ren, x - 1.0f32, top - 1.0f32, w + 2.0f32, h + 2.0f32, th.accent, 0.3f32);
		fill(ren, x, top, w, h, panel_color(th, 0.10f32), 1.0f32);
	};
	// swallow clicks on the panel itself
	add_hit(u, action::NONE, 0, x, top, w, h);

	const dim = mix(th.fg, th.bg, 0.45f32);
	draw_text(u, cv, "Notifications", x + 16.0f32 * s, top + (head - cv.lh) / 2.0f32, th.fg, 1.0f32);
	const cw = text_w(u, cv, "Clear");
	const cx = x + w - cw - 16.0f32 * s;
	const chot = over(u, cx - 6.0f32 * s, top, cw + 12.0f32 * s, head);
	draw_text(u, cv, "Clear", cx, top + (head - cv.lh) / 2.0f32, if (chot) th.accent else dim, 1.0f32);
	add_hit(u, action::NOTES_CLEAR, 0, cx - 6.0f32 * s, top, cw + 12.0f32 * s, head);
	fill(ren, x, top + head - 1.0f32, w, 1.0f32, dim, 0.25f32);

	if (len(u.notes) == 0) {
		draw_text(u, cv, "Nothing yet", x + 16.0f32 * s, top + head + 16.0f32 * s, dim, 1.0f32);
		return;
	};

	const view_h = h - head;
	const total = (len(u.notes): f32) * row_h;
	const limit = if (total > view_h) total - view_h else 0.0f32;
	if (u.note_scroll < 0.0f32) {
		u.note_scroll = 0.0f32;
	};
	if (u.note_scroll > limit) {
		u.note_scroll = limit;
	};
	const clip = irect { x = x: int, y = (top + head): int, w = w: int, h = view_h: int };
	sdl_set_render_clip_rect(ren, &clip);
	const first = (u.note_scroll / row_h): size;
	for (let i = first; i < len(u.notes); i += 1) {
		const y = top + head + (i: f32) * row_h - u.note_scroll;
		if (y > top + h) {
			break;
		};
		const n = &u.notes[i];
		const hov = over(u, x, y, w, row_h) && u.my >= top + head;
		if (hov) {
			fill(ren, x, y, w, row_h, th.fg, 0.07f32);
		};
		fill(ren, x, y + 4.0f32 * s, 3.0f32 * s, row_h - 8.0f32 * s, level_color(n.level), 1.0f32);
		const tx = x + 16.0f32 * s;
		const age = if (n.pinned) strings::dup("pinned")! else age_text(sdl_get_ticks() - n.at);
		defer free(age);
		const aw = text_w(u, cv, age);
		draw_text(u, cv, age, x + w - aw - 14.0f32 * s, y + 6.0f32 * s, dim, 0.8f32);
		if (n.fresh) {
			fill(ren, x + w - aw - 26.0f32 * s, y + 6.0f32 * s + cv.lh / 2.0f32 - 3.0f32 * s, 6.0f32 * s, 6.0f32 * s, th.accent, 1.0f32);
		};
		draw_text(u, cv, n.title, tx, y + 6.0f32 * s, th.fg, 1.0f32);
		let lines: []str = [];
		defer free(lines);
		const whole = wrap_text(u, cv, n.body, w - 32.0f32 * s, 2, &lines);
		for (let j = 0z; j < len(lines); j += 1) {
			const last = j + 1 == len(lines) && !whole;
			draw_text(u, cv, lines[j], tx, y + 6.0f32 * s + ((j + 1): f32) * cv.lh, dim, 1.0f32);
			if (last) {
				const lw = text_w(u, cv, lines[j]);
				draw_text(u, cv, "…", tx + lw, y + 6.0f32 * s + ((j + 1): f32) * cv.lh, dim, 1.0f32);
			};
		};
		fill(ren, x + 12.0f32 * s, y + row_h - 1.0f32, w - 24.0f32 * s, 1.0f32, dim, 0.12f32);
		if (y + row_h > top + head && y < top + h) {
			add_hit(u, action::NOTE_ROW, i, x, y, w, row_h);
		};
	};
	sdl_set_render_clip_rect(ren, null);
};

// ---- cards ----

fn draw_cards(u: *ui, cv: *canvas, th: *theme::theme) void = {
	if (len(u.cards) == 0) {
		return;
	};
	const s = cv.scale;
	const ren = cv.ren;
	const w = if (CARD_W * s > cv.w - 24.0f32 * s) cv.w - 24.0f32 * s else CARD_W * s;
	let bottom = cv.h - STATUS_H * s - 14.0f32 * s;
	// a pinned card may grow up to the top of the window
	const room = (((bottom - TOOLBAR_H * s - 40.0f32 * s) / cv.lh): size) - 2;
	for (let i = len(u.cards); i > 0; i -= 1) {
		const c = &u.cards[i - 1];
		let lines: []str = [];
		defer free(lines);
		const whole = wrap_text(u, cv, c.body, w - 40.0f32 * s, if (c.left < 0.0f32) room else 5, &lines);
		const h = cv.lh * ((1 + len(lines)): f32) + 22.0f32 * s;
		const slide = (1.0f32 - anim::smooth(c.k)) * (w + 24.0f32 * s);
		const x = cv.w - w - 14.0f32 * s + slide;
		const y = bottom - h;
		const dim = mix(th.fg, th.bg, 0.4f32);
		if (th.retro) {
			fill(ren, x, y, w, h, theme::rgb { r = 255, g = 255, b = 225 }, 1.0f32);
			outline(ren, x, y, w, h, theme::rgb { r = 118, g = 118, b = 118 }, 1.0f32);
		} else {
			rrect(u, ren, x - 1.0f32, y - 1.0f32, w + 2.0f32, h + 2.0f32, 12.0f32 * s, level_color(c.level), 0.45f32);
			rrect(u, ren, x, y, w, h, 12.0f32 * s, panel_color(th, 0.14f32), 0.98f32);
		};
		const ink = if (th.retro) theme::rgb { r = 26, g = 26, b = 26 } else th.fg;
		fill(ren, x + 10.0f32 * s, y + 10.0f32 * s, 3.0f32 * s, h - 20.0f32 * s, level_color(c.level), 1.0f32);
		const tx = x + 22.0f32 * s;
		draw_text(u, cv, c.title, tx, y + 10.0f32 * s, ink, 1.0f32);
		for (let j = 0z; j < len(lines); j += 1) {
			draw_text(u, cv, lines[j], tx, y + 10.0f32 * s + ((j + 1): f32) * cv.lh, if (th.retro) ink else dim, 1.0f32);
			if (j + 1 == len(lines) && !whole) {
				draw_text(u, cv, "…", tx + text_w(u, cv, lines[j]), y + 10.0f32 * s + ((j + 1): f32) * cv.lh, dim, 1.0f32);
			};
		};
		const xw = text_w(u, cv, "x");
		draw_text(u, cv, "x", x + w - xw - 14.0f32 * s, y + 8.0f32 * s, dim, 1.0f32);
		if (!c.closing) {
			add_hit(u, action::CARD_OPEN, i - 1, x, y, w, h);
			add_hit(u, action::CARD_CLOSE, i - 1, x + w - xw - 26.0f32 * s, y, xw + 26.0f32 * s, 30.0f32 * s);
		};
		bottom = y - 10.0f32 * s;
	};
};

// ---- what happened, as the app reports it ----

fn notice(a: *app, level: u8, src: str, title: str, body: str, go: action, pop: bool) void =
	ui_notify(&a.u, level, src, title, body, go, pop, false);

// Opens what a notification points at.
fn note_go(a: *app, go: action) void = switch (go) {
case action::BUILD =>
	a.bp.open = true;
case action::NONE => void;
case =>
	run_action(a, go);
};

// What's new, once per version; the text is part of the build.
fn news_check(a: *app) void = {
	const seen = session::news_seen();
	defer free(seen);
	if (seen == VERSION) {
		return;
	};
	session::news_mark(VERSION);
	const title = fmt::asprintf("What's new in {}", VERSION)!;
	defer free(title);
	ui_notify(&a.u, 0, "news", title, NEWS, action::NONE, false, false);
};

def NEWS: str = "- a rabbit that watches your cursor\n- Project, Activity: a year of commits\n- git waits until you trust a folder\n- much less CPU when idle";
