// Git tab of the sidebar: branch, commit message, staged and changed files.

use anim;
use fmt;
use git;
use paths;
use strings;
use theme;

// Rows are numbered like change_at() does: the changes first, then the untracked directories.
fn change_at(r: *git::repo, i: size) (*git::change | void) = {
	if (i < len(r.changes)) {
		return &r.changes[i];
	};
	i -= len(r.changes);
	if (i < len(r.dirs)) {
		return &r.dirs[i];
	};
};

fn in_index(c: *git::change) bool =
	c.state != git::state::CONFLICT && c.state != git::state::IGNORED
		&& c.x != '.' && c.x != '?' && c.x != '!';

fn in_tree(c: *git::change) bool =
	c.state == git::state::CONFLICT
		|| (c.state != git::state::IGNORED && c.y != '.');

// Ignored directories never get here: only untracked ones are worth committing.
fn dir_listed(c: *git::change) bool = c.state == git::state::UNTRACKED;

fn side_state(c: *git::change, staged: bool) git::state = {
	if (c.state == git::state::CONFLICT) {
		return c.state;
	};
	const k = if (staged) c.x else c.y;
	switch (k) {
	case 'A' => return git::state::ADDED;
	case 'D' => return git::state::DELETED;
	case 'R', 'C' => return git::state::RENAMED;
	case '?' => return git::state::UNTRACKED;
	case => return git::state::MODIFIED;
	};
};

// Pixels of text from the end of s that fit in w.
fn tail_of(u: *ui, cv: *canvas, s: str, w: f32) str = {
	if (text_w(u, cv, s) <= w) {
		return s;
	};
	const b = strings::toutf8(s);
	let from = 0z;
	for (from < len(b)) {
		from += 1;
		for (from < len(b) && (b[from] & 0xC0) == 0x80) {
			from += 1;
		};
		const t = strings::fromutf8_unsafe(b[from..]);
		if (text_w(u, cv, t) <= w) {
			return t;
		};
	};
	return "";
};

// The longest start of s that fits in w, and what is left of s after it.
fn fit(u: *ui, cv: *canvas, s: str, w: f32) (str, str) = {
	if (text_w(u, cv, s) <= w) {
		return (s, "");
	};
	const b = strings::toutf8(s);
	let end = len(b);
	for (end > 0) {
		end -= 1;
		for (end > 0 && (b[end] & 0xC0) == 0x80) {
			end -= 1;
		};
		const t = strings::fromutf8_unsafe(b[..end]);
		if (text_w(u, cv, t) <= w) {
			return (t, strings::fromutf8_unsafe(b[end..]));
		};
	};
	return ("", s);
};

// A small flat button; returns whether it was drawn as enabled.
fn flat_button(
	u: *ui,
	cv: *canvas,
	th: *theme::theme,
	act: action,
	arg: size,
	label: str,
	x: f32,
	y: f32,
	w: f32,
	h: f32,
	on: bool,
	primary: bool,
) void = {
	const s = cv.scale;
	const k = hover_k(u, act, on && over(u, x, y, w, h));
	if (primary) {
		fill(cv.ren, x, y, w, h, th.accent, if (on) 0.85f32 + 0.15f32 * k else 0.18f32);
	} else {
		fill(cv.ren, x, y, w, h, th.fg, 0.06f32 + 0.08f32 * k);
	};
	const col = if (primary && on) th.bg else if (on) th.fg else mix(th.fg, th.bg, 0.5f32);
	const tw = text_w(u, cv, label);
	draw_text(u, cv, label, x + (w - tw) / 2.0f32, y + (h - cv.lh) / 2.0f32, col, 1.0f32);
	add_hit(u, if (on) act else action::NONE, arg, x, y, w, h);
};

fn draw_git_panel(u: *ui, cv: *canvas, th: *theme::theme, w: f32, top: f32, bot: f32) void = {
	const s = cv.scale;
	const ren = cv.ren;
	const dim = mix(th.fg, th.bg, 0.4f32);
	const r = match (u.repo) {
	case let r: *git::repo => yield r;
	case null =>
		const msg = if (u.git_locked) "Folder not trusted" else "Not a git repository";
		draw_text(u, cv, msg, (w - text_w(u, cv, msg)) / 2.0f32, top + 28.0f32 * s, dim, 1.0f32);
		if (u.git_locked) {
			const label = "Trust folder…";
			const bw = button_w(u, cv, label);
			flat_button(u, cv, th, action::TRUST_FOLDER, 0, label, (w - bw) / 2.0f32,
				top + 38.0f32 * s + cv.lh, bw, cv.lh + 10.0f32 * s, true, true);
		};
		return;
	};
	// the sidebar's own clip, put back after the message field has used its own
	const side = irect { x = 0, y = top: int, w = w: int, h = (bot - top): int };
	const pad = 12.0f32 * s;
	const inner = w - 2.0f32 * pad - 3.0f32 * s;
	// A clip rectangle with a negative width means "no clip" to SDL, so a sidebar that is
	// almost closed must not get as far as the message field.
	if (inner < 8.0f32 * s) {
		return;
	};
	let y = top + 6.0f32 * s;

	// Branch and how far it is from its upstream.
	let bx = pad;
	bx += draw_text(u, cv, r.branch, bx, y, th.accent, 1.0f32) + 10.0f32 * s;
	if (r.ahead > 0 || r.behind > 0) {
		const ab = fmt::asprintf("{}{}{}{}", if (r.ahead > 0) "↑" else "",
			if (r.ahead > 0) fmt::asprintf("{}", r.ahead)! else "",
			if (r.behind > 0) " ↓" else "",
			if (r.behind > 0) fmt::asprintf("{}", r.behind)! else "")!;
		defer free(ab);
		draw_text(u, cv, ab, bx, y, dim, 1.0f32);
	};
	y += cv.lh + 10.0f32 * s;

	// Message field: grows with its text up to six lines.
	const text = strings::fromutf8_unsafe(u.cmsg);
	let nl = 1z;
	for (let c .. u.cmsg) {
		if (c == '\n') {
			nl += 1;
		};
	};
	const vis = if (nl < 3) 3z else if (nl > 6) 6z else nl;
	const mh = (vis: f32) * cv.lh + 12.0f32 * s;
	fill(ren, pad, y, inner, mh, th.bg, 0.55f32);
	const edge = if (u.cmsg_focus) th.accent else th.fg;
	const ea = if (u.cmsg_focus) 0.9f32 else 0.18f32;
	fill(ren, pad, y, inner, 1.0f32, edge, ea);
	fill(ren, pad, y + mh - 1.0f32, inner, 1.0f32, edge, ea);
	fill(ren, pad, y, 1.0f32, mh, edge, ea);
	fill(ren, pad + inner - 1.0f32, y, 1.0f32, mh, edge, ea);
	add_hit(u, action::GIT_MSG, 0, pad, y, inner, mh);
	const clip = irect { x = pad: int, y = y: int, w = inner: int, h = mh: int };
	sdl_set_render_clip_rect(ren, &clip);
	if (len(u.cmsg) == 0) {
		draw_text(u, cv, "Message", pad + 8.0f32 * s, y + 6.0f32 * s, dim, 0.8f32);
		if (u.cmsg_focus) {
			fill(ren, pad + 7.0f32 * s, y + 6.0f32 * s, 1.0f32 * s, cv.lh, th.fg, 0.9f32);
		};
	} else {
		// the last lines stay visible when the text is longer than the field
		let lines: []str = [];
		defer free(lines);
		let rest = text;
		for (true) {
			const (head, tail) = strings::cut(rest, "\n");
			append(lines, head)!;
			if (len(tail) == 0 && !strings::contains(rest, "\n")) {
				break;
			};
			rest = tail;
		};
		const first = if (len(lines) > vis) len(lines) - vis else 0z;
		for (let i = first; i < len(lines); i += 1) {
			const ly = y + 6.0f32 * s + ((i - first): f32) * cv.lh;
			const shown = tail_of(u, cv, lines[i], inner - 16.0f32 * s);
			const lw = draw_text(u, cv, shown, pad + 8.0f32 * s, ly, th.fg, 1.0f32);
			if (u.cmsg_focus && i == len(lines) - 1) {
				fill(ren, pad + 8.0f32 * s + lw + 1.0f32, ly, 1.0f32 * s, cv.lh, th.fg, 0.9f32);
			};
		};
	};
	sdl_set_render_clip_rect(ren, &side);
	y += mh + 8.0f32 * s;

	// Commit.
	const label = if (r.n_staged > 0)
		fmt::asprintf("Commit ({})", r.n_staged)!
	else
		strings::dup("Commit")!;
	defer free(label);
	const ready = r.n_staged > 0 && len(strings::trim(text)) > 0;
	const bh = 30.0f32 * s;
	flat_button(u, cv, th, action::GIT_COMMIT, 0, label, pad, y, inner, bh, ready, true);
	y += bh + 6.0f32 * s;

	if (len(u.git_err) > 0) {
		const red = git_color(git::state::DELETED);
		let rest = strings::trim(strings::fromutf8_unsafe(u.git_err));
		for (let n = 0z; n < 4 && len(rest) > 0; n += 1) {
			const (line, after) = strings::cut(rest, "\n");
			const cut_at = fit(u, cv, line, inner);
			draw_text(u, cv, cut_at.0, pad, y, red, if (n == 0) 1.0f32 else 0.8f32);
			y += cv.lh;
			rest = strings::trim(if (len(cut_at.1) > 0) strings::fromutf8_unsafe(strings::toutf8(rest)[len(cut_at.0)..]) else after);
		};
		y += 4.0f32 * s;
	};
	fill(ren, 0.0, y, w - 3.0f32 * s, 1.0f32, th.fg, 0.1f32);
	y += 1.0f32;

	// Staged and changed files scroll together below the form.
	const row_h = cv.lh * 1.25f32;
	const list_top = y;
	const list_h = bot - list_top;
	let n_idx = 0z;
	let n_tree = 0z;
	for (let i = 0z; i < len(r.changes); i += 1) {
		if (in_index(&r.changes[i])) {
			n_idx += 1;
		};
		if (in_tree(&r.changes[i])) {
			n_tree += 1;
		};
	};
	for (let i = 0z; i < len(r.dirs); i += 1) {
		if (dir_listed(&r.dirs[i])) {
			n_tree += 1;
		};
	};
	const heads = (if (n_idx > 0) 1z else 0z) + (if (n_tree > 0) 1z else 0z);
	const content = ((n_idx + n_tree + heads): f32) * row_h + 10.0f32 * s;
	let max_scroll = content - list_h;
	if (max_scroll < 0.0f32) {
		max_scroll = 0.0f32;
	};
	if (u.tree_scroll > max_scroll) {
		u.tree_scroll = max_scroll;
	};
	if (u.tree_scroll < 0.0f32) {
		u.tree_scroll = 0.0f32;
	};
	u.tree_scroll_cur = anim::approach(u.tree_scroll_cur, u.tree_scroll, 18.0f32, u.dt, 0.3f32);
	if (u.tree_scroll_cur != u.tree_scroll) {
		u.busy = true;
	};
	if (n_idx + n_tree == 0) {
		draw_text(u, cv, "Nothing to commit", pad, list_top + 14.0f32 * s, dim, 1.0f32);
		return;
	};

	const lclip = irect { x = 0, y = list_top: int, w = w: int, h = list_h: int };
	sdl_set_render_clip_rect(ren, &lclip);
	let ry = list_top - u.tree_scroll_cur;
	for (let pass = 0z; pass < 2; pass += 1) {
		const staged = pass == 0;
		const count = if (staged) n_idx else n_tree;
		if (count == 0) {
			continue;
		};
		const head = fmt::asprintf("{} ({})", if (staged) "Staged" else "Changes", count)!;
		defer free(head);
		draw_text(u, cv, head, pad, ry + (row_h - cv.lh) / 2.0f32, dim, 1.0f32);
		// one symbol for the whole section, the same as the per-file buttons
		const sym = if (staged) "−" else "+";
		const aact = if (staged) action::GIT_UNSTAGE_ALL else action::GIT_STAGE_ALL;
		const ax = w - 3.0f32 * s - row_h - 4.0f32 * s;
		if (ry + row_h > list_top && ry < bot) {
			const ak = hover_k(u, aact, over(u, ax, ry, row_h, row_h));
			fill(ren, ax, ry, row_h, row_h, th.fg, 0.08f32 * ak);
			draw_text(u, cv, sym, ax + (row_h - text_w(u, cv, sym)) / 2.0f32, ry + (row_h - cv.lh) / 2.0f32, th.fg, 0.9f32);
			add_hit(u, aact, 0, ax, ry, row_h, row_h);
		};
		ry += row_h;

		const total = len(r.changes) + len(r.dirs);
		for (let i = 0z; i < total; i += 1) {
			const c = match (change_at(r, i)) {
			case let c: *git::change => yield c;
			case void => continue;
			};
			const listed = if (i >= len(r.changes)) !staged && dir_listed(c)
				else if (staged) in_index(c) else in_tree(c);
			if (!listed) {
				continue;
			};
			defer ry += row_h;
			if (ry + row_h <= list_top || ry >= bot) {
				continue;
			};
			const hover = over(u, 0.0, ry, w - 3.0f32 * s, row_h) && u.my >= list_top;
			if (hover) {
				fill(ren, 0.0, ry, w - 3.0f32 * s, row_h, th.fg, 0.06f32);
			};
			const st = side_state(c, staged);
			const bw = row_h;
			const bx2 = w - 3.0f32 * s - bw - 4.0f32 * s;
			let hy = ry;
			let hh = row_h;
			if (hy < list_top) {
				hh -= list_top - hy;
				hy = list_top;
			};
			if (hy + hh > bot) {
				hh = bot - hy;
			};
			add_hit(u, action::GIT_ROW, i, 0.0, hy, bx2, hh);
			const ty = ry + (row_h - cv.lh) / 2.0f32;
			const tag = git_letter(st);
			draw_text(u, cv, tag, pad, ty, git_color(st), 1.0f32);
			const name = paths::basename(strings::trimsuffix(c.path, "/"));
			const rc = irect { x = (pad + 18.0f32 * s): int, y = ry: int, w = (if (bx2 - pad - 18.0f32 * s < 1.0f32) 1.0f32 else bx2 - pad - 18.0f32 * s): int, h = row_h: int };
			sdl_set_render_clip_rect(ren, &rc);
			const label = if (strings::hassuffix(c.path, "/"))
				fmt::asprintf("{}/", name)!
			else
				strings::dup(name)!;
			defer free(label);
			const nw = draw_text(u, cv, label, pad + 18.0f32 * s, ty, th.fg, 1.0f32);
			const dir = paths::dirname(strings::trimsuffix(c.path, "/"));
			if (dir != "." && len(dir) > 0) {
				draw_text(u, cv, dir, pad + 18.0f32 * s + nw + 8.0f32 * s, ty, dim, 0.8f32);
			};
			sdl_set_render_clip_rect(ren, &lclip);
			// per-file action, shown while the row is under the mouse
			if (hover) {
				const sym = if (staged) "−" else "+";
				const sk = hover_k(u, if (staged) action::GIT_UNSTAGE_ONE else action::GIT_STAGE_ONE,
					over(u, bx2, ry, bw, row_h));
				fill(ren, bx2, ry, bw, row_h, th.fg, 0.08f32 * sk);
				draw_text(u, cv, sym, bx2 + (bw - text_w(u, cv, sym)) / 2.0f32, ty, th.fg, 0.9f32);
				add_hit(u, if (staged) action::GIT_UNSTAGE_ONE else action::GIT_STAGE_ONE, i, bx2, hy, bw, hh);
			};
		};
	};
	sdl_set_render_clip_rect(ren, null);
};
