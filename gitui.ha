// Git in the editor: tree colors and the status bar, change bars in the gutter, a peek at the
// old text with stage/revert, jumping between changes and the blame of the cursor line.

use session;
use trust;
use buffer;
use bytes;
use editor;
use fmt;
use git;
use paths;
use pet;
use strings;
use theme;
use time;

// How often the cheap "did HEAD or the index move" check runs, and the longest a full status
// may go stale (work tree changes made by other programs show up this way).
def GIT_POLL_MS: u64 = 700;
def GIT_REFRESH_MS: u64 = 3000;
// Edits are diffed this long after the last keystroke, blame after a calmer pause.
def GIT_DIFF_MS: u64 = 80;
def GIT_BLAME_MS: u64 = 500;
// A blame run that took longer than this makes the next ones rarer.
def GIT_SLOW_MS: u64 = 120;
// Blame is skipped for texts bigger than this.
def GIT_BLAME_MAX: size = 600 * 1024;
// Old lines shown in the peek before it says "… more".
def PEEK_LINES: size = 10;

// What the editor knows about one open file.
type gdoc = struct {
	path: str,
	// path inside the repository; only meaningful when inrepo
	rel: str,
	inrepo: bool,
	// untracked and ignored files get no marks
	skip: bool,
	base: []u8,
	index: []u8,
	// repository generation the texts were read at
	gen: u64,
	loaded: bool,
	hunks: []git::hunk,
	staged: []bool,
	// edit counter the diff is wanted for, and whether it has been computed
	seen: u64,
	fresh: bool,
	due: u64,
	// grows with every recomputation, so the view knows to refresh its copy
	rev: u64,
};

type gstate = struct {
	on: bool,
	blame_on: bool,
	repo: nullable *git::repo,
	// folder the repository was opened from
	dir: str,
	// repository left alone until its folder is trusted, and the last one we said so about
	locked: str,
	told: str,
	ask: str,
	docs: []gdoc,
	gen_seen: u64,
	next_poll: u64,
	next_refresh: u64,
	force: bool,

	// what the view was last given
	shown_path: str,
	shown_rev: u64,

	// blame of the current file, valid for the text it was asked about
	bl: git::blame,
	bl_have: bool,
	bl_path: str,
	bl_serial: u64,
	bl_gen: u64,
	bl_due: u64,
	bl_wait: u64,
	bl_rev: u64,
	// text under the cursor line and what it was built from
	ghost: str,
	ghost_line: size,
	ghost_rev: u64,

	// the peek over a changed block
	peek: bool,
	peek_idx: size,
	peek_serial: u64,
};

fn git_new() gstate = gstate {
	on = true,
	blame_on = true,
	repo = null,
	dir = "",
	locked = "",
	told = "",
	ask = "",
	docs = [],
	gen_seen = 0,
	next_poll = 0,
	next_refresh = 0,
	force = false,
	shown_path = "",
	shown_rev = 0,
	bl = git::blame { commits = [], lines = [] },
	bl_have = false,
	bl_path = "",
	bl_serial = 0,
	bl_gen = 0,
	bl_due = 0,
	bl_wait = GIT_BLAME_MS,
	bl_rev = 0,
	ghost = "",
	ghost_line = 0,
	ghost_rev = 0,
	peek = false,
	peek_idx = 0,
	peek_serial = 0,
};

fn gdoc_drop(d: *gdoc) void = {
	free(d.path);
	free(d.rel);
	free(d.base);
	free(d.index);
	free(d.hunks);
	free(d.staged);
};

fn git_drop_repo(g: *gstate) void = {
	for (let i = 0z; i < len(g.docs); i += 1) {
		gdoc_drop(&g.docs[i]);
	};
	delete(g.docs[..]);
	match (g.repo) {
	case let r: *git::repo =>
		git::finish(r);
		free(r);
	case null => void;
	};
	g.repo = null;
	if (len(g.dir) > 0) {
		free(g.dir);
	};
	g.dir = "";
	if (len(g.locked) > 0) free(g.locked);
	g.locked = "";
	g.shown_path = "";
	g.shown_rev = 0;
	blame_drop(g);
	g.peek = false;
};

fn blame_drop(g: *gstate) void = {
	if (g.bl_have) {
		git::blame_finish(&g.bl);
		g.bl = git::blame { commits = [], lines = [] };
		g.bl_have = false;
	};
	if (len(g.bl_path) > 0) {
		free(g.bl_path);
	};
	g.bl_path = "";
	if (len(g.ghost) > 0) {
		free(g.ghost);
	};
	g.ghost = "";
};

fn git_finish(a: *app) void = {
	git::forget_passphrase();
	git_drop_repo(&a.g);
	free(a.g.docs);
	if (len(a.g.told) > 0) free(a.g.told);
	if (len(a.g.ask) > 0) free(a.g.ask);
};

// Config: `git = off` leaves everything alone, `git.blame = off` hides the blame text.
fn git_configure(a: *app, on: bool, blame_on: bool) void = {
	a.g.on = on;
	a.g.blame_on = blame_on;
};

// Asks for a fresh status on the next frame: after saving, file operations, and the like.
fn git_poke(a: *app) void = {
	a.g.force = true;
};

fn git_closed(a: *app, path: str) void = {
	const g = &a.g;
	for (let i = 0z; i < len(g.docs); i += 1) {
		if (g.docs[i].path == path) {
			gdoc_drop(&g.docs[i]);
			delete(g.docs[i]);
			return;
		};
	};
};

// Folder whose repository matters now: the project, or the folder of the current file.
fn git_wanted_dir(a: *app) str = {
	if (len(a.root) > 0) {
		return a.root;
	};
	const p = cur(a).path;
	if (len(p) == 0) {
		return "";
	};
	return paths::dirname(p);
};

fn gdoc_for(a: *app, path: str) *gdoc = {
	const g = &a.g;
	for (let i = 0z; i < len(g.docs); i += 1) {
		if (g.docs[i].path == path) {
			return &g.docs[i];
		};
	};
	append(g.docs, gdoc {
		path = strings::dup(path)!,
		rel = "",
		inrepo = false,
		skip = true,
		base = [],
		index = [],
		gen = 0,
		loaded = false,
		hunks = [],
		staged = [],
		seen = 0,
		fresh = false,
		due = 0,
		rev = 1,
	})!;
	return &g.docs[len(g.docs) - 1];
};

fn hunks_overlap(h: git::hunk, from: size, count: size) bool = {
	if (h.new_len == 0 || count == 0) {
		return h.new_start <= from + count && h.new_start + h.new_len >= from;
	};
	return h.new_start < from + count && h.new_start + h.new_len > from;
};

fn gdoc_diff(gd: *gdoc, text: []u8) void = {
	free(gd.hunks);
	free(gd.staged);
	gd.hunks = git::diff(gd.base, text);
	// alloc([x...], 0) aborts in Hare
	gd.staged = if (len(gd.hunks) == 0) [] else alloc([false...], len(gd.hunks))!;
	// a block whose lines match the index is staged already
	if (!bytes::equal(gd.base, gd.index)) {
		const ih = git::diff(gd.index, text);
		defer free(ih);
		for (let i = 0z; i < len(gd.hunks); i += 1) {
			const h = gd.hunks[i];
			let touched = false;
			for (let x .. ih) {
				if (hunks_overlap(x, h.new_start, h.new_len)) {
					touched = true;
					break;
				};
			};
			gd.staged[i] = !touched;
		};
	};
	gd.rev += 1;
};

// Its config can name programs for git to run (hooks, filters and more), so a folder
// that came from somewhere else is not handed to git before the user says so.
fn git_load(a: *app, now: u64) void = {
	const g = &a.g;
	const top = match (git::find_top(g.dir)) {
	case let t: str => yield t;
	case void => return;
	};
	if (!trust::has(a.trusted, top)) {
		g.locked = top;
		if (top != g.told) {
			if (len(g.told) > 0) free(g.told);
			g.told = strings::dup(top)!;
			notice(a, 1, "git", "Git is off", "This folder is not trusted yet. Click to decide.", action::TRUST_GIT, true);
		};
		return;
	};
	free(top);
	match (git::open(g.dir)) {
	case let r: git::repo =>
		g.repo = alloc(r)!;
		g.gen_seen = r.generation;
		g.next_refresh = now + GIT_REFRESH_MS;
	case void => void;
	};
};

fn git_ask_trust(a: *app) void = {
	if (len(a.g.locked) == 0) {
		return;
	};
	if (len(a.g.ask) > 0) free(a.g.ask);
	a.g.ask = fmt::asprintf("Trust {}?", paths::basename(a.g.locked))!;
	// the dialog owns the list and frees it
	let items: []str = [];
	append(items, strings::dup("Trust this folder")!)!;
	append(items, strings::dup("Keep git off")!)!;
	ui_open_list(&a.u, action::TRUST_GIT, a.g.ask,
		"Its git config can run any program.", items);
};

fn git_trust_pick(a: *app, at: size) void = {
	ui_close_prompt(&a.u);
	if (at != 0 || len(a.g.locked) == 0) {
		return;
	};
	const next = trust::add(a.trusted, a.g.locked);
	free(a.trusted);
	a.trusted = next;
	session::trusted_save(a.trusted);
};

// Per-frame work. Returns true while something is waiting to be recomputed, so the loop
// wakes up in time.
fn git_tick(a: *app) bool = {
	const g = &a.g;
	if (!g.on) {
		a.u.repo = null;
		a.u.git_branch = "";
		a.u.git_locked = false;
		return false;
	};
	const now = sdl_get_ticks();
	const dir = git_wanted_dir(a);
	const unlocked = len(g.locked) > 0 && trust::has(a.trusted, g.locked);
	if (dir != g.dir || unlocked) {
		// dir may point into g.dir, which the drop frees
		const want = strings::dup(dir)!;
		git_drop_repo(g);
		// remembered, so a folder without a repository is not retried every frame
		g.dir = want;
		if (len(want) > 0) {
			git_load(a, now);
		};
	};
	a.u.git_locked = len(g.locked) > 0;
	const r = match (g.repo) {
	case let r: *git::repo => yield r;
	case null =>
		a.u.repo = null;
		a.u.git_branch = "";
		publish_changes(a, null);
		return false;
	};

	if (g.force || now >= g.next_poll) {
		g.next_poll = now + GIT_POLL_MS;
		if (g.force || now >= g.next_refresh || git::moved(r)) {
			git::refresh(r);
			const took = sdl_get_ticks() - now;
			// a slow status is asked for less often
			const gap = if (took * 25 > GIT_REFRESH_MS) took * 25 else GIT_REFRESH_MS;
			g.next_refresh = sdl_get_ticks() + gap;
			g.force = false;
			if (r.generation != g.gen_seen) {
				g.gen_seen = r.generation;
			};
		};
	};

	a.u.repo = r;
	a.u.git_branch = r.branch;
	a.u.git_ahead = r.ahead;
	a.u.git_behind = r.behind;
	a.u.git_staged = r.n_staged;
	a.u.git_changed = r.n_changed;
	a.u.git_conflict = r.n_conflict;

	const d = cur(a);
	if (len(d.path) == 0) {
		publish_changes(a, null);
		return false;
	};
	const gd = gdoc_for(a, d.path);
	let waiting = false;

	if (!gd.inrepo || !gd.loaded) {
		match (git::rel(r, d.path)) {
		case let p: str =>
			if (!gd.inrepo || gd.rel != p) {
				if (len(gd.rel) > 0) {
					free(gd.rel);
				};
				gd.rel = strings::dup(p)!;
			};
			gd.inrepo = true;
		case void =>
			gd.inrepo = false;
		};
	};
	if (!gd.inrepo || huge(d)) {
		publish_changes(a, null);
		return false;
	};

	// marks only for files git tracks (or has staged): a new file would be one big green bar
	const st = git::state_of(r, gd.rel, false);
	const skip = st == git::state::UNTRACKED || st == git::state::IGNORED;
	if (skip != gd.skip) {
		gd.skip = skip;
		gd.fresh = false;
		gd.rev += 1;
	};
	if (gd.skip) {
		publish_changes(a, null);
		return false;
	};

	if (!gd.loaded || gd.gen != r.generation) {
		free(gd.base);
		free(gd.index);
		gd.base = git::base_text(r, gd.rel);
		gd.index = git::index_text(r, gd.rel);
		gd.gen = r.generation;
		gd.loaded = true;
		gd.fresh = false;
		gd.due = 0;
	};

	const serial = d.ed.last.serial;
	if (gd.seen != serial || !gd.loaded) {
		gd.seen = serial;
		gd.fresh = false;
		gd.due = now + GIT_DIFF_MS;
	};
	if (!gd.fresh) {
		if (now >= gd.due) {
			const text = buffer::to_bytes(&d.ed.buf);
			defer free(text);
			gdoc_diff(gd, text);
			gd.fresh = true;
		} else {
			waiting = true;
		};
	};
	publish_changes(a, gd);

	if (g.peek && g.peek_serial != serial) {
		g.peek = false;
	};
	if (blame_tick(a, r, gd, now)) {
		waiting = true;
	};
	return waiting;
};

// Gives the view its copy of the blocks when they changed.
fn publish_changes(a: *app, gd: nullable *gdoc) void = {
	const g = &a.g;
	match (gd) {
	case let gd: *gdoc =>
		if (g.shown_path == gd.path && g.shown_rev == gd.rev) {
			return;
		};
		delete(a.v.changes[..]);
		for (let i = 0z; i < len(gd.hunks); i += 1) {
			const h = gd.hunks[i];
			const k: u8 = switch (git::edit_of(h)) {
			case git::edit::ADDED => yield 0;
			case git::edit::MODIFIED => yield 1;
			case git::edit::DELETED => yield 2;
			};
			append(a.v.changes, vchange {
				first = h.new_start, count = h.new_len, kind = k, staged = gd.staged[i],
			})!;
		};
		if (len(g.shown_path) > 0) {
			free(g.shown_path);
		};
		g.shown_path = strings::dup(gd.path)!;
		g.shown_rev = gd.rev;
	case null =>
		if (len(a.v.changes) > 0) {
			delete(a.v.changes[..]);
		};
		if (len(g.shown_path) > 0) {
			free(g.shown_path);
			g.shown_path = "";
		};
		g.shown_rev = 0;
	};
};

fn blame_tick(a: *app, r: *git::repo, gd: *gdoc, now: u64) bool = {
	const g = &a.g;
	if (!g.blame_on) {
		return false;
	};
	const d = cur(a);
	const serial = d.ed.last.serial;
	const same = g.bl_path == d.path && g.bl_serial == serial && g.bl_gen == r.generation;
	if (same) {
		return false;
	};
	// the old answer does not fit the text any more; the ghost line hides until the new one
	if (g.bl_serial != serial || g.bl_path != d.path || g.bl_gen != r.generation) {
		if (g.bl_have && (g.bl_path != d.path || g.bl_serial != serial)) {
			blame_hide(g);
		};
		if (g.bl_due == 0 || g.bl_due < now && !g.bl_have) {
			g.bl_due = now + g.bl_wait;
		};
	};
	if (g.bl_due > now) {
		return true;
	};
	g.bl_due = 0;
	if (d.ed.buf.length > GIT_BLAME_MAX) {
		g.bl_path = swap_str(g.bl_path, d.path);
		g.bl_serial = serial;
		g.bl_gen = r.generation;
		return false;
	};
	const text = buffer::to_bytes(&d.ed.buf);
	defer free(text);
	const t0 = sdl_get_ticks();
	const res = git::blame_of(r, gd.rel, text);
	const took = sdl_get_ticks() - t0;
	g.bl_wait = if (took > GIT_SLOW_MS) GIT_BLAME_MS + took * 5 else GIT_BLAME_MS;
	blame_hide(g);
	match (res) {
	case let b: git::blame =>
		g.bl = b;
		g.bl_have = true;
	case void => void;
	};
	g.bl_path = swap_str(g.bl_path, d.path);
	g.bl_serial = serial;
	g.bl_gen = r.generation;
	g.bl_rev += 1;
	return false;
};

fn swap_str(old: str, new: str) str = {
	if (len(old) > 0) {
		free(old);
	};
	return strings::dup(new)!;
};

fn blame_hide(g: *gstate) void = {
	if (g.bl_have) {
		git::blame_finish(&g.bl);
		g.bl = git::blame { commits = [], lines = [] };
		g.bl_have = false;
	};
	g.bl_rev += 1;
};

// ---- jumping and the peek ----

fn git_doc(a: *app) (*gdoc | void) = {
	if (!a.g.on || a.g.repo is null) {
		return;
	};
	const d = cur(a);
	for (let i = 0z; i < len(a.g.docs); i += 1) {
		if (a.g.docs[i].path == d.path && a.g.docs[i].inrepo && !a.g.docs[i].skip) {
			return &a.g.docs[i];
		};
	};
};

fn peek_open(a: *app, idx: size) void = {
	a.g.peek = true;
	a.g.peek_idx = idx;
	a.g.peek_serial = cur(a).ed.last.serial;
};

// Goes to the next (or previous) changed block and opens the peek on it.
fn git_step(a: *app, forward: bool) void = {
	const gd = match (git_doc(a)) {
	case let g: *gdoc => yield g;
	case void =>
		say(a, "No git changes in this file");
		return;
	};
	if (len(gd.hunks) == 0) {
		say(a, "No changes against HEAD");
		return;
	};
	const d = cur(a);
	const here = buffer::line_of(&d.ed.buf, d.ed.cur);
	let pick = len(gd.hunks);
	if (forward) {
		for (let i = 0z; i < len(gd.hunks); i += 1) {
			if (gd.hunks[i].new_start > here) {
				pick = i;
				break;
			};
		};
		if (pick == len(gd.hunks)) {
			pick = 0;
		};
	} else {
		for (let i = len(gd.hunks); i > 0; i -= 1) {
			if (gd.hunks[i - 1].new_start < here) {
				pick = i - 1;
				break;
			};
		};
		if (pick == len(gd.hunks)) {
			pick = len(gd.hunks) - 1;
		};
	};
	jump_to_hunk(a, gd, pick);
};

fn jump_to_hunk(a: *app, gd: *gdoc, idx: size) void = {
	const d = cur(a);
	const b = &d.ed.buf;
	let line = gd.hunks[idx].new_start;
	if (line >= buffer::line_count(b)) {
		line = buffer::line_count(b) - 1;
	};
	editor::set_cursor(&d.ed, buffer::line_start(b, line), false);
	peek_open(a, idx);
};

// A click on a change bar in the gutter. Returns true when it was one.
fn git_gutter_click(a: *app, x: f32, y: f32) bool = {
	const gd = match (git_doc(a)) {
	case let g: *gdoc => yield g;
	case void => return false;
	};
	const cv = &a.ecv;
	const b = &cur(a).ed.buf;
	const gw = gutter_w(cv, buffer::line_count(b));
	if (x < cv.ox + gw - 16.0f32 * cv.scale || x > cv.ox + gw || y < cv.oy || y > cv.oy + cv.h) {
		return false;
	};
	const rel = y - (cv.oy + a.v.pad_y * cv.scale) + a.v.scroll_y;
	if (rel < 0.0f32) {
		return false;
	};
	let line = (rel / cv.lh): size;
	if (a.v.wrapped && len(a.v.wpre) > 1) {
		const last = len(a.v.wpre) - 2;
		line = if (line >= a.v.wpre[last + 1]) last + 1 else vrow_line(&a.v, line);
	};
	for (let i = 0z; i < len(gd.hunks); i += 1) {
		const h = gd.hunks[i];
		const hit = if (h.new_len == 0) line == h.new_start
			else line >= h.new_start && line < h.new_start + h.new_len;
		if (hit) {
			if (a.g.peek && a.g.peek_idx == i) {
				a.g.peek = false;
			} else {
				peek_open(a, i);
			};
			return true;
		};
	};
	return false;
};

fn git_key(a: *app, k: key_event) bool = {
	if (!a.g.on) {
		return false;
	};
	if (k.key == SDLK_ESCAPE && a.g.peek) {
		a.g.peek = false;
		return true;
	};
	if (k.key == SDLK_F7) {
		git_step(a, (k.mods & KMOD_SHIFT) == 0);
		return true;
	};
	return false;
};

fn git_peek_close(a: *app) void = {
	a.g.peek = false;
};

// ---- actions ----

// Puts the old text of the block back into the buffer, as one undo step.
fn git_revert(a: *app) void = {
	const g = &a.g;
	const gd = match (git_doc(a)) {
	case let x: *gdoc => yield x;
	case void => return;
	};
	if (!g.peek || g.peek_idx >= len(gd.hunks)) {
		return;
	};
	const h = gd.hunks[g.peek_idx];
	const d = cur(a);
	const b = &d.ed.buf;
	const lines = buffer::line_count(b);
	const old = editor::normalize_eol(&d.ed, git::slice_lines(gd.base, h.old_start, h.old_len));
	defer free(old);
	const before = buffer::to_bytes(b);
	defer free(before);

	switch (git::edit_of(h)) {
	case git::edit::MODIFIED =>
		const from = buffer::line_start(b, h.new_start);
		const to = buffer::line_end(b, h.new_start + h.new_len - 1);
		editor::replace_text(&d.ed, from, to - from, old);
	case git::edit::ADDED =>
		let from = buffer::line_start(b, h.new_start);
		let to = b.length;
		if (h.new_start + h.new_len < lines) {
			to = buffer::line_start(b, h.new_start + h.new_len);
		} else if (h.new_start > 0) {
			// the block runs to the end: take the newline before it instead
			from = buffer::line_end(b, h.new_start - 1);
		};
		editor::replace_text(&d.ed, from, to - from, []);
	case git::edit::DELETED =>
		const nl = editor::eol(&d.ed);
		let text: []u8 = [];
		defer free(text);
		let at = b.length;
		if (h.new_start < lines) {
			at = buffer::line_start(b, h.new_start);
			append(text, old...)!;
			append(text, nl...)!;
		} else {
			append(text, nl...)!;
			append(text, old...)!;
		};
		editor::replace_text(&d.ed, at, 0, text);
	};
	g.peek = false;
	say(a, "Change reverted (Ctrl+Z to undo)");
	const after = buffer::to_bytes(b);
	defer free(after);
	grave_compare(a, d.path, before, after);
};

fn git_stage_hunk(a: *app) void = {
	const g = &a.g;
	const gd = match (git_doc(a)) {
	case let x: *gdoc => yield x;
	case void => return;
	};
	const r = match (g.repo) {
	case let r: *git::repo => yield r;
	case null => return;
	};
	if (!g.peek || g.peek_idx >= len(gd.hunks)) {
		return;
	};
	const h = gd.hunks[g.peek_idx];
	const d = cur(a);
	const text = buffer::to_bytes(&d.ed.buf);
	defer free(text);
	match (git::stage_hunk(r, gd.rel, gd.index, text, h.new_start, h.new_len)) {
	case void =>
		say(a, "Change staged");
		g.peek = false;
		git_poke(a);
	case let e: str =>
		defer free(e);
		say(a, e);
	};
};

fn git_file_stage(a: *app, stage: bool) void = {
	const g = &a.g;
	const r = match (g.repo) {
	case let r: *git::repo => yield r;
	case null =>
		say(a, "Not in a git repository");
		return;
	};
	const d = cur(a);
	const p = match (git::rel(r, d.path)) {
	case let p: str => yield p;
	case void =>
		say(a, "This file is not in the repository");
		return;
	};
	const ok = if (stage) git::stage(r, p) else git::unstage(r, p);
	if (ok) {
		say(a, if (stage) "File staged" else "File unstaged");
		git_poke(a);
	} else {
		say(a, "git could not do that");
	};
};

fn git_action(a: *app, act: action) void = {
	switch (act) {
	case action::GIT_STAGE =>
		git_stage_hunk(a);
	case action::GIT_REVERT =>
		git_revert(a);
	case action::GIT_NEXT =>
		git_step(a, true);
	case action::GIT_PREV =>
		git_step(a, false);
	case action::GIT_CLOSE =>
		a.g.peek = false;
	case action::GIT_STAGE_FILE =>
		git_file_stage(a, true);
	case action::GIT_UNSTAGE_FILE =>
		git_file_stage(a, false);
	case => void;
	};
};

// ---- the sidebar tab ----

fn git_set_err(a: *app, msg: str) void = {
	delete(a.u.git_err[..]);
	append(a.u.git_err, strings::toutf8(msg)...)!;
};

fn git_commit(a: *app) void = {
	const r = match (a.g.repo) {
	case let r: *git::repo => yield r;
	case null => return;
	};
	const msg = strings::trim(strings::fromutf8_unsafe(a.u.cmsg));
	if (len(msg) == 0 || r.n_staged == 0) {
		return;
	};
	match (git::commit_staged(r, msg)) {
	case let e: str =>
		git_set_err(a, e);
		notice(a, 2, "git", "Commit failed", e, action::GIT_PANEL, true);
		const text = strings::fromutf8_unsafe(a.u.git_err);
		if (strings::contains(text, "passphrase") || strings::contains(text, "askpass")
				|| strings::contains(text, "Load key")) {
			// the signing key is locked: ask for its passphrase and try again
			git::forget_passphrase();
			ui_open_prompt(&a.u, action::GIT_PASS, "Passphrase for the signing key",
				"Kept in memory until you quit", "");
			a.u.prompt_secret = true;
		};
		free(e);
	case void =>
		pet::shipped(&a.pet.p, sdl_get_ticks());
		delete(a.u.cmsg[..]);
		delete(a.u.git_err[..]);
		a.u.cmsg_focus = false;
		say(a, "Committed");
		notice(a, 0, "git", "Committed", msg, action::NONE, false);
	};
	git_poke(a);
};

fn git_panel_action(a: *app, act: action) void = {
	const r = match (a.g.repo) {
	case let r: *git::repo => yield r;
	case null => return;
	};
	switch (act) {
	case action::GIT_COMMIT =>
		git_commit(a);
	case action::GIT_STAGE_ALL =>
		if (!git::stage_all(r)) {
			git_set_err(a, "git could not stage the changes");
		};
		git_poke(a);
	case action::GIT_UNSTAGE_ALL =>
		if (!git::unstage_all(r)) {
			git_set_err(a, "git could not unstage the changes");
		};
		git_poke(a);
	case action::GIT_STAGE_ONE, action::GIT_UNSTAGE_ONE =>
		const c = match (change_at(r, a.u.picked)) {
		case let c: *git::change => yield c;
		case void => return;
		};
		const ok = if (act == action::GIT_STAGE_ONE) git::stage(r, c.path) else git::unstage(r, c.path);
		if (!ok) {
			git_set_err(a, "git could not do that");
		};
		git_poke(a);
	case action::GIT_ROW =>
		const c = match (change_at(r, a.u.picked)) {
		case let c: *git::change => yield c;
		case void => return;
		};
		if (strings::hassuffix(c.path, "/") || c.state == git::state::DELETED) {
			return;
		};
		const p = fmt::asprintf("{}/{}", r.top, c.path)!;
		defer free(p);
		if (p != cur(a).path) {
			load_document(a, p);
		};
	case => void;
	};
};

// Keys while the message field has the keyboard. Returns false for keys that are not its own.
fn git_msg_key(a: *app, k: key_event) bool = {
	const ctrl = (k.mods & KMOD_CTRL) != 0;
	const shift = (k.mods & KMOD_SHIFT) != 0;
	if (k.key == SDLK_ESCAPE) {
		a.u.cmsg_focus = false;
	} else if (k.key == SDLK_RETURN) {
		if (shift) {
			ui_cmsg_insert(&a.u, strings::toutf8("\n"));
		} else {
			git_commit(a);
		};
	} else if (k.key == SDLK_BACKSPACE) {
		ui_cmsg_backspace(&a.u);
	} else if (ctrl && is_letter(k.key, SDLK_V)) {
		match (sdl_get_clipboard_text()) {
		case let p: *[*]u8 =>
			let n = 0z;
			for (p[n] != 0) {
				n += 1;
			};
			ui_cmsg_insert(&a.u, p[0..n]);
			sdl_free(p: *opaque);
		case null => void;
		};
	} else {
		return false;
	};
	return true;
};

// ---- drawing ----

fn detab(s: str) str = {
	let out: []u8 = [];
	for (let c .. strings::toutf8(s)) {
		if (c == '\t') {
			append(out, strings::toutf8("    ")...)!;
		} else {
			append(out, c)!;
		};
	};
	return strings::fromutf8_unsafe(out);
};

fn button_w(u: *ui, cv: *canvas, label: str) f32 = text_w(u, cv, label) + 24.0f32 * cv.scale;

fn git_draw(a: *app, cv: *canvas, th: *theme::theme) void = {
	if (!a.g.on || a.gv.active) {
		return;
	};
	draw_ghost(a, cv, th);
	draw_peek(a, cv, th);
};

// The blame of the cursor line, faded, after the end of the line.
fn draw_ghost(a: *app, full: *canvas, th: *theme::theme) void = {
	const g = &a.g;
	if (!g.blame_on || !g.bl_have || a.g.peek) {
		return;
	};
	const d = cur(a);
	const b = &d.ed.buf;
	const line = buffer::line_of(b, d.ed.cur);
	if (line >= len(g.bl.lines) || g.bl.lines[line] >= len(g.bl.commits)) {
		return;
	};
	if (g.ghost_rev != g.bl_rev || g.ghost_line != line || len(g.ghost) == 0) {
		const c = g.bl.commits[g.bl.lines[line]];
		if (len(g.ghost) > 0) {
			free(g.ghost);
		};
		if (c.fresh) {
			g.ghost = strings::dup("You, not committed yet")!;
		} else {
			const now = time::now(time::clock::REALTIME).sec;
			const when = git::ago(now, c.time);
			defer free(when);
			g.ghost = fmt::asprintf("{}, {} · {}", c.author, when, c.summary)!;
		};
		g.ghost_rev = g.bl_rev;
		g.ghost_line = line;
	};
	const cv = &a.ecv;
	const y = line_top(&a.v, cv, line) + ((line_rows(&a.v, line) - 1): f32) * cv.lh;
	const x = line_end_x(&a.v, cv, b, line) + 36.0f32 * cv.scale;
	if (y + cv.lh < cv.oy || y > cv.oy + cv.h) {
		return;
	};
	const clip = irect { x = cv.ox: int, y = cv.oy: int, w = cv.w: int, h = cv.h: int };
	sdl_set_render_clip_rect(cv.ren, &clip);
	draw_text(&a.u, full, g.ghost, x, y + (cv.lh - full.lh) / 2.0f32, mix(th.fg, th.bg, 0.62f32), 0.85f32);
	sdl_set_render_clip_rect(cv.ren, null);
};

fn draw_peek(a: *app, full: *canvas, th: *theme::theme) void = {
	const g = &a.g;
	if (!g.peek) {
		return;
	};
	const gd = match (git_doc(a)) {
	case let x: *gdoc => yield x;
	case void =>
		g.peek = false;
		return;
	};
	if (g.peek_idx >= len(gd.hunks) || g.peek_serial != cur(a).ed.last.serial) {
		g.peek = false;
		return;
	};
	const u = &a.u;
	const ecv = &a.ecv;
	const s = ecv.scale;
	const ren = full.ren;
	const h = gd.hunks[g.peek_idx];
	const staged = gd.staged[g.peek_idx];
	const edit = git::edit_of(h);
	const b = &cur(a).ed.buf;
	const gw = gutter_w(ecv, buffer::line_count(b));

	// the old text, a few lines of it
	const old = git::slice_lines(gd.base, h.old_start, h.old_len);
	let rows: []str = [];
	defer free(rows);
	let hidden = 0z;
	if (h.old_len > 0) {
		const parts = strings::split(strings::fromutf8_unsafe(old), "\n")!;
		defer free(parts);
		for (let p .. parts) {
			if (len(rows) >= PEEK_LINES) {
				hidden += 1;
			} else {
				append(rows, detab(strings::rtrim(p, '\r')))!;
			};
		};
	};
	defer for (let r .. rows) {
		free(r);
	};

	const lh = full.lh;
	const head_h = 34.0f32 * s;
	let body_n = len(rows);
	if (hidden > 0) {
		body_n += 1;
	};
	if (h.old_len == 0) {
		body_n = 1;
	};
	const w = if (ecv.w - gw - 40.0f32 * s < 720.0f32 * s) ecv.w - gw - 40.0f32 * s else 720.0f32 * s;
	const ph = head_h + (body_n: f32) * lh + 14.0f32 * s;
	const px = ecv.ox + gw + 10.0f32 * s;
	const anchor = if (h.new_len > 0) h.new_start + h.new_len - 1 else h.new_start;
	let py = line_top(&a.v, ecv, anchor) + lh + 4.0f32 * s;
	if (py + ph > ecv.oy + ecv.h - 4.0f32 * s) {
		py = line_top(&a.v, ecv, h.new_start) - ph - 4.0f32 * s;
	};
	if (py < ecv.oy + 4.0f32 * s) {
		py = ecv.oy + 4.0f32 * s;
	};

	const clip = irect { x = ecv.ox: int, y = ecv.oy: int, w = ecv.w: int, h = ecv.h: int };
	sdl_set_render_clip_rect(ren, &clip);
	const kc = change_color(switch (edit) {
	case git::edit::ADDED => yield 0;
	case git::edit::MODIFIED => yield 1;
	case git::edit::DELETED => yield 2;
	});
	rrect(u, ren, px - 1.0f32, py - 1.0f32, w + 2.0f32, ph + 2.0f32, 10.0f32 * s, kc, 0.45f32);
	rrect(u, ren, px, py, w, ph, 10.0f32 * s, panel_color(th, 0.10f32), 0.98f32);
	// a click inside the panel must not reach the editor underneath
	add_hit(u, action::NONE, 0, px, py, w, ph);

	const dim = mix(th.fg, th.bg, 0.45f32);
	const title = switch (edit) {
	case git::edit::ADDED => yield fmt::asprintf("Added {} line{}", h.new_len, if (h.new_len == 1) "" else "s")!;
	case git::edit::DELETED => yield fmt::asprintf("Removed {} line{}", h.old_len, if (h.old_len == 1) "" else "s")!;
	case git::edit::MODIFIED => yield fmt::asprintf("Changed {} → {} lines", h.old_len, h.new_len)!;
	};
	defer free(title);
	const pos = fmt::asprintf("{} of {}", g.peek_idx + 1, len(gd.hunks))!;
	defer free(pos);
	const ty = py + (head_h - lh) / 2.0f32;
	fill(ren, px + 12.0f32 * s, py + head_h / 2.0f32 - 4.0f32 * s, 3.0f32 * s, 8.0f32 * s, kc, 1.0f32);
	let tx = px + 22.0f32 * s;
	tx += draw_text(u, full, title, tx, ty, th.fg, 1.0f32) + 12.0f32 * s;
	draw_text(u, full, pos, tx, ty, dim, 1.0f32);

	// buttons from the right
	const bh = 26.0f32 * s;
	const by = py + (head_h - bh) / 2.0f32;
	let bx = px + w - 8.0f32 * s;
	const labels: [_](str, action) = [
		("×", action::GIT_CLOSE),
		("↓", action::GIT_NEXT),
		("↑", action::GIT_PREV),
		("Revert", action::GIT_REVERT),
	];
	for (let l .. labels) {
		const bw = button_w(u, full, l.0);
		bx -= bw;
		tbutton(u, full, th, l.1, l.0, bx, by, bh, false, false);
		bx -= 4.0f32 * s;
	};
	if (staged) {
		const bw = text_w(u, full, "staged") + 14.0f32 * s;
		bx -= bw;
		draw_text(u, full, "staged", bx + 7.0f32 * s, ty, git_color(git::state::ADDED), 1.0f32);
	} else {
		const bw = button_w(u, full, "Stage");
		bx -= bw;
		tbutton(u, full, th, action::GIT_STAGE, "Stage", bx, by, bh, false, false);
	};

	// body
	fill(ren, px + 10.0f32 * s, py + head_h - 1.0f32, w - 20.0f32 * s, 1.0f32, th.fg, 0.10f32);
	let y = py + head_h + 2.0f32 * s;
	if (h.old_len == 0) {
		draw_text(u, full, "New lines, not in HEAD", px + 22.0f32 * s, y, dim, 1.0f32);
	} else {
		const red = change_color(2);
		for (let r .. rows) {
			fill(ren, px + 8.0f32 * s, y, w - 16.0f32 * s, lh, red, 0.10f32);
			draw_text(u, full, "−", px + 14.0f32 * s, y, red, 0.9f32);
			draw_text(u, full, r, px + 30.0f32 * s, y, th.fg, 0.9f32);
			y += lh;
		};
		if (hidden > 0) {
			const m = fmt::asprintf("… {} more", hidden)!;
			defer free(m);
			draw_text(u, full, m, px + 30.0f32 * s, y, dim, 1.0f32);
		};
	};
	sdl_set_render_clip_rect(ren, null);
};
