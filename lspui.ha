use buffer;
use config;
use editor;
use fmt;
use intel;
use lsp;
use paths;
use strings;
use theme;

type lclient = struct {
	lang: str,
	c: lsp::client,
};

// What we told the server about an open file.
type ldoc = struct {
	path: str,
	lang: str,
	serial: u64,
	version: u32,
};

type lstate = struct {
	on: bool,
	overrides: []config::server,
	clients: []*lclient,
	// Languages with no server (or one that died); not retried this session.
	skip: []str,
	docs: []ldoc,
	diags: []lsp::diagnostics,
	marks_path: str,
	marks_dirty: bool,
	next_token: u64,

	hov_at: u64,
	hov_x: f32,
	hov_y: f32,
	hov_asked: bool,
	hov_token: u64,
	hov_text: str,
	hov_diag: str,
	// Where the popup hangs, in buffer pixels.
	hov_px: f32,
	hov_py: f32,

	comp_open: bool,
	comp_token: u64,
	comp_all: []lsp::item,
	comp_view: []size,
	comp_sel: size,
	comp_anchor: size,
	comp_cur: size,

	jump_token: u64,

	// language whose server is being installed in the terminal, "" when none
	wanted: str,
	wanted_at: u64,
};

fn lsp_new() lstate = lstate {
	on = true,
	overrides = [],
	clients = [],
	skip = [],
	docs = [],
	diags = [],
	marks_path = "",
	marks_dirty = false,
	next_token = 1,
	hov_at = 0,
	hov_x = 0.0,
	hov_y = 0.0,
	hov_asked = false,
	hov_token = 0,
	hov_text = "",
	hov_diag = "",
	hov_px = 0.0,
	hov_py = 0.0,
	comp_open = false,
	comp_token = 0,
	comp_all = [],
	comp_view = [],
	comp_sel = 0,
	comp_anchor = 0,
	comp_cur = 0,
	jump_token = 0,
	wanted = "",
	wanted_at = 0,
};

fn lsp_configure(l: *lstate, cfg: *config::config) void = {
	l.on = cfg.lsp;
	for (let s .. cfg.servers) {
		append(l.overrides, config::server {
			lang = strings::dup(s.lang)!,
			cmd = strings::dup(s.cmd)!,
		})!;
	};
};

fn lsp_finish(l: *lstate) void = {
	for (let c .. l.clients) {
		lsp::stop(&c.c);
		lsp::finish(&c.c);
		free(c.lang);
		free(c);
	};
	free(l.clients);
	for (let s .. l.skip) free(s);
	free(l.skip);
	for (let d .. l.docs) {
		free(d.path);
		free(d.lang);
	};
	free(l.docs);
	for (let d .. l.diags) lsp::finish_event(d);
	free(l.diags);
	for (let o .. l.overrides) {
		free(o.lang);
		free(o.cmd);
	};
	free(l.overrides);
	drop(l.marks_path);
	drop(l.hov_text);
	drop(l.hov_diag);
	lsp_comp_drop(l);
	free(l.comp_all);
	free(l.comp_view);
};

// "" is a literal until something is stored in it.
fn drop(s: str) void = if (len(s) > 0) free(s);

fn is_word(c: u8) bool = (c >= 48 && c <= 57) || (c >= 65 && c <= 90)
	|| (c >= 97 && c <= 122) || c == 95 || c >= 0x80;

fn skipped(l: *lstate, lang: str) bool = {
	for (let s .. l.skip) if (s == lang) return true;
	return false;
};

fn client_of(a: *app, lang: str) (*lclient | void) = {
	const l = &a.l;
	for (let c .. l.clients) if (c.lang == lang) return c;
	if (!l.on || skipped(l, lang)) return;
	append(l.skip, strings::dup(lang)!)!; // cleared again below on success

	let override = "";
	let overridden = false;
	for (let o .. l.overrides) {
		if (o.lang == lang) {
			override = o.cmd;
			overridden = true;
		};
	};
	if (overridden && len(override) == 0) return;
	const argv = match (lsp::find_server(lang, override)) {
	case let v: []str => yield v;
	case void => return;
	};
	defer {
		for (let s .. argv) free(s);
		free(argv);
	};
	// not the folder selected in the tree: trust was checked for this one
	const root = if (len(a.root) > 0) a.root else paths::dirname(cur(a).path);
	match (lsp::start(argv, root, lang)) {
	case let c: lsp::client =>
		const lc = alloc(lclient { lang = strings::dup(lang)!, c = c })!;
		append(l.clients, lc)!;
		for (let i = 0z; i < len(l.skip); i += 1) {
			if (l.skip[i] == lang) {
				free(l.skip[i]);
				delete(l.skip[i]);
				break;
			};
		};
		return lc;
	case let e: lsp::error =>
		say(a, fmt::asprintf("language server: {}", lsp::strerror(e))!);
		return;
	};
};

// Hare files are served by our own analyzer unless a server is configured for them.
fn builtin(a: *app) bool = {
	const l = &a.l;
	if (!l.on || huge(cur(a)) || !strings::hassuffix(cur(a).path, ".ha")) return false;
	for (let o .. l.overrides) if (o.lang == "hare") return false;
	return true;
};

fn intel_root(a: *app) str = {
	if (len(a.root) > 0) return a.root;
	const p = cur(a).path;
	return match (strings::rindex(p, '/')) {
	case let i: size => yield strings::fromutf8_unsafe(strings::toutf8(p)[..i]);
	case => yield "";
	};
};

fn lsp_for_doc(a: *app) (*lclient | void) = {
	const d = cur(a);
	if (len(d.path) == 0 || huge(d)) return;
	const lang = lsp::language_id(d.path);
	if (len(lang) == 0) return;
	// a server builds and loads what the project tells it to
	if (len(lsp_blocked(a, d.path)) > 0) return;
	return client_of(a, lang);
};

fn find_ldoc(l: *lstate, path: str) (size | void) = {
	for (let i = 0z; i < len(l.docs); i += 1) {
		if (l.docs[i].path == path) return i;
	};
};

fn send_change(c: *lclient, ld: *ldoc, ed: *editor::editor) void = {
	const text = buffer::to_bytes(&ed.buf);
	defer free(text);
	ld.version += 1;
	ld.serial = ed.last.serial;
	lsp::change(&c.c, ld.path, ld.version, text);
};

// Pushes pending edits to the server right now (before a request that depends on them).
fn lsp_flush(a: *app) void = {
	const c = match (lsp_for_doc(a)) {
	case let c: *lclient => yield c;
	case void => return;
	};
	const d = cur(a);
	match (find_ldoc(&a.l, d.path)) {
	case let i: size =>
		if (a.l.docs[i].serial != d.ed.last.serial) {
			send_change(c, &a.l.docs[i], &d.ed);
		};
	case void => void;
	};
};

// Once per frame. Returns true while something is waiting on a timer or the server.
fn lsp_tick(a: *app) bool = {
	const l = &a.l;
	let waiting = false;
	if (!l.on) {
		a.u.lsp_state = 0;
		return false;
	};
	const d = cur(a);
	const now = sdl_get_ticks();

	if (len(l.wanted) > 0 && now - l.wanted_at >= 2000) {
		l.wanted_at = now;
		if (len(lsp::installed(l.wanted, server_override(l, l.wanted))) > 0) {
			l.wanted = "";
			lsp_retry(l);
		};
	};

	match (lsp_for_doc(a)) {
	case let c: *lclient =>
		match (find_ldoc(l, d.path)) {
		case let i: size =>
			if (l.docs[i].serial != d.ed.last.serial) {
				if (now - a.last_input >= 200) {
					send_change(c, &l.docs[i], &d.ed);
				} else {
					waiting = true;
				};
			};
		case void =>
			verify_release(a, d.path);
			const text = buffer::to_bytes(&d.ed.buf);
			defer free(text);
			lsp::open(&c.c, d.path, text);
			append(l.docs, ldoc {
				path = strings::dup(d.path)!,
				lang = strings::dup(c.lang)!,
				serial = d.ed.last.serial,
				version = 1,
			})!;
			l.marks_dirty = true;
		};
		a.u.lsp_name = c.c.name;
		a.u.lsp_state = if (c.c.ready) 2 else 1;
		if (!c.c.ready) waiting = true;
	case void =>
		a.u.lsp_state = 0;
		const lang = if (len(d.path) > 0 && !builtin(a)) lsp::language_id(d.path) else "";
		if (len(lang) > 0) {
			const folder = lsp_blocked(a, d.path);
			// say it only when there is a server that would have started
			if (a.tr.fresh && len(folder) > 0 && !server_off(l, lang)
					&& len(lsp::installed(lang, server_override(l, lang))) > 0) {
				trust_warn(a, folder);
			};
			a.tr.fresh = false;
		};
	};
	if (builtin(a)) {
		a.u.lsp_name = "hare";
		a.u.lsp_state = 2;
	};

	// answers
	for (let i = 0z; i < len(l.clients); i += 1) {
		const c = l.clients[i];
		lsp::poll(&c.c);
		const evs = lsp::take_events(&c.c);
		for (let e .. evs) lsp_event(a, e);
		free(evs);
		if (c.c.dead) {
			say(a, fmt::asprintf("{} stopped", c.c.name)!);
			if (a.gv.vf.temp_lang == c.lang) verify_forget(&a.gv.vf);
			append(l.skip, strings::dup(c.lang)!)!;
			lsp::stop(&c.c);
			lsp::finish(&c.c);
			free(c.lang);
			free(c);
			delete(l.clients[i]);
			i -= 1;
		};
	};

	if (l.marks_dirty || l.marks_path != d.path) {
		lsp_marks(a);
	};

	// hover after the mouse rests
	if (l.hov_at != 0 && !l.hov_asked && now - l.hov_at >= 450) {
		lsp_hover_ask(a);
	};
	if (l.hov_at != 0 && !l.hov_asked) waiting = true;

	if (l.comp_open) lsp_comp_follow(a);
	return waiting;
};

fn lsp_event(a: *app, e: lsp::event) void = {
	const l = &a.l;
	match (e) {
	case let d: lsp::diagnostics =>
		for (let i = 0z; i < len(l.diags); i += 1) {
			if (l.diags[i].path == d.path) {
				lsp::finish_event(l.diags[i]);
				delete(l.diags[i]);
				break;
			};
		};
		append(l.diags, d)!;
		l.marks_dirty = true;
	case let h: lsp::hover =>
		if (h.token == l.hov_token) {
			drop(l.hov_text);
			l.hov_text = h.text;
		} else {
			free(h.text);
		};
	case let loc: lsp::location =>
		if (loc.token == l.jump_token) {
			lsp_jump(a, loc.path, loc.line, loc.col);
		};
		free(loc.path);
	case let c: lsp::completion =>
		if (c.token == l.comp_token && !l.comp_open) {
			lsp_comp_show(a, c.items);
		} else {
			lsp::finish_event(c);
		};
	case let r: lsp::references =>
		verify_answer(a, r);
	case let n: lsp::nothing =>
		if (n.token == l.jump_token) say(a, "No definition found");
	};
};

// ---- positions ----

fn offset_to_lc(ed: *editor::editor, pos: size) (uint, uint) = {
	const b = &ed.buf;
	const line = buffer::line_of(b, pos);
	const ls = buffer::line_start(b, line);
	let bytes: []u8 = [];
	defer free(bytes);
	buffer::slice_into(b, ls, pos, &bytes);
	return (line: uint, lsp::utf16_col(bytes, len(bytes)));
};

fn lc_to_offset(ed: *editor::editor, line: uint, col: uint) size = {
	const b = &ed.buf;
	let ln = line: size;
	if (ln >= buffer::line_count(b)) ln = buffer::line_count(b) - 1;
	const ls = buffer::line_start(b, ln);
	const le = buffer::line_end(b, ln);
	let bytes: []u8 = [];
	defer free(bytes);
	buffer::slice_into(b, ls, le, &bytes);
	return ls + lsp::byte_col(bytes, col);
};

// ---- diagnostics ----

fn lsp_marks(a: *app) void = {
	const l = &a.l;
	const d = cur(a);
	l.marks_dirty = false;
	drop(l.marks_path);
	l.marks_path = strings::dup(d.path)!;
	delete(a.v.marks[..]);
	a.u.lsp_err = 0;
	a.u.lsp_warn = 0;
	for (let ds .. l.diags) {
		if (ds.path != d.path) continue;
		for (let it .. ds.items) {
			if (len(a.v.marks) >= 500) break;
			append(a.v.marks, mark {
				from = lc_to_offset(&d.ed, it.line, it.col),
				to = lc_to_offset(&d.ed, it.end_line, it.end_col),
				sev = it.severity,
			})!;
			if (it.severity == 1) a.u.lsp_err += 1;
			if (it.severity == 2) a.u.lsp_warn += 1;
		};
	};
	build_marks(a, d);
};

// ---- hover ----

fn lsp_hover_clear(a: *app) void = {
	const l = &a.l;
	l.hov_at = 0;
	l.hov_asked = false;
	drop(l.hov_text);
	drop(l.hov_diag);
	l.hov_text = "";
	l.hov_diag = "";
};

// Called on every mouse move over the editor.
fn lsp_hover_move(a: *app, x: f32, y: f32) void = {
	const l = &a.l;
	if (!l.on) return;
	const had = len(l.hov_text) > 0 || len(l.hov_diag) > 0;
	const dx = x - l.hov_x;
	const dy = y - l.hov_y;
	if (dx * dx + dy * dy < 16.0f32 && (l.hov_at != 0 || had)) return;
	lsp_hover_clear(a);
	l.hov_x = x;
	l.hov_y = y;
	l.hov_at = sdl_get_ticks();
};

fn lsp_hover_ask(a: *app) void = {
	const l = &a.l;
	l.hov_asked = true;
	const d = cur(a);
	const pos = view_hit(&a.v, &a.ecv, &d.ed, l.hov_x, l.hov_y);
	const b = &d.ed.buf;
	const line = buffer::line_of(b, pos);
	const le = buffer::line_end(b, line);
	if (pos >= le || buffer::line_start(b, line) == le) return;

	// diagnostics under the pointer need no round trip
	let msgs: []str = [];
	defer free(msgs);
	for (let ds .. l.diags) {
		if (ds.path != d.path) continue;
		for (let it .. ds.items) {
			const from = lc_to_offset(&d.ed, it.line, it.col);
			const to = lc_to_offset(&d.ed, it.end_line, it.end_col);
			if (pos >= from && pos < to || (from == to && pos == from)) {
				append(msgs, it.message)!;
			};
		};
	};
	build_messages(a, d, pos, &msgs);
	if (len(msgs) > 0) {
		drop(l.hov_diag);
		l.hov_diag = strings::join("\n", msgs...)!;
	};
	l.hov_px = l.hov_x;
	l.hov_py = l.hov_y;

	if (builtin(a)) {
		const text = buffer::to_bytes(&d.ed.buf);
		defer free(text);
		let ictx = intel::new(intel_root(a));
		defer intel::ctx_finish(&ictx);
		match (intel::lookup(&ictx, d.path, text, pos)) {
		case let h: intel::hit =>
			drop(l.hov_text);
			l.hov_text = strings::dup(h.text)!;
			intel::hit_finish(h);
		case void => void;
		};
		return;
	};

	const c = match (lsp_for_doc(a)) {
	case let c: *lclient => yield c;
	case void => return;
	};
	if (!c.c.ready) return;
	lsp_flush(a);
	const (ln, col) = offset_to_lc(&d.ed, pos);
	l.hov_token = l.next_token;
	l.next_token += 1;
	lsp::hover_at(&c.c, d.path, ln, col, l.hov_token);
};

// ---- go to definition ----

fn lsp_definition(a: *app, pos: size) void = {
	const l = &a.l;
	if (builtin(a)) {
		const d = cur(a);
		const text = buffer::to_bytes(&d.ed.buf);
		defer free(text);
		let ictx = intel::new(intel_root(a));
		defer intel::ctx_finish(&ictx);
		match (intel::lookup(&ictx, d.path, text, pos)) {
		case let h: intel::hit =>
			defer intel::hit_finish(h);
			lsp_jump_offset(a, h.path, h.at);
		case void =>
			say(a, "No definition found");
		};
		return;
	};
	const c = match (lsp_for_doc(a)) {
	case let c: *lclient => yield c;
	case void =>
		say(a, "No language server for this file");
		return;
	};
	if (!c.c.ready) {
		say(a, "Language server is still starting");
		return;
	};
	lsp_flush(a);
	const d = cur(a);
	const (ln, col) = offset_to_lc(&d.ed, pos);
	l.jump_token = l.next_token;
	l.next_token += 1;
	lsp::definition_at(&c.c, d.path, ln, col, l.jump_token);
};

fn lsp_jump_offset(a: *app, path: str, at: size) void = {
	if (path != cur(a).path) {
		if (!load_document(a, path)) return;
	};
	editor::set_cursor(&cur(a).ed, at, false);
};

fn lsp_jump(a: *app, path: str, line: uint, col: uint) void = {
	if (path != cur(a).path) {
		if (!load_document(a, path)) return;
	};
	const d = cur(a);
	editor::set_cursor(&d.ed, lc_to_offset(&d.ed, line, col), false);
};

// ---- completion ----

fn lsp_comp_drop(l: *lstate) void = {
	for (let it .. l.comp_all) {
		free(it.label);
		free(it.text);
		free(it.detail);
		free(it.sort);
	};
	delete(l.comp_all[..]);
	delete(l.comp_view[..]);
};

fn lsp_comp_close(a: *app) void = {
	a.l.comp_open = false;
	lsp_comp_drop(&a.l);
};

fn word_start(ed: *editor::editor) size = {
	const b = &ed.buf;
	let p = ed.cur;
	for (p > 0 && is_word(buffer::byte_at(b, p - 1))) p -= 1;
	return p;
};

fn lsp_complete(a: *app) void = {
	const l = &a.l;
	if (builtin(a)) {
		const d = cur(a);
		const text = buffer::to_bytes(&d.ed.buf);
		defer free(text);
		let ictx = intel::new(intel_root(a));
		defer intel::ctx_finish(&ictx);
		const found = intel::complete(&ictx, d.path, text, d.ed.cur);
		defer intel::items_finish(found);
		lsp_comp_close(a);
		l.comp_anchor = word_start(&d.ed);
		let items: []lsp::item = [];
		for (let i .. found) {
			append(items, lsp::item {
				label = strings::dup(i.label)!,
				text = strings::dup(i.label)!,
				detail = strings::dup(i.detail)!,
				sort = strings::dup(i.label)!,
				kind = i.kind,
			})!;
		};
		lsp_comp_show(a, items);
		return;
	};
	const c = match (lsp_for_doc(a)) {
	case let c: *lclient => yield c;
	case void =>
		say(a, "No language server for this file");
		return;
	};
	if (!c.c.ready) return;
	lsp_flush(a);
	const d = cur(a);
	l.comp_anchor = word_start(&d.ed);
	l.comp_token = l.next_token;
	l.next_token += 1;
	lsp_comp_close(a);
	const (ln, col) = offset_to_lc(&d.ed, d.ed.cur);
	lsp::completion_at(&c.c, d.path, ln, col, l.comp_token);
};

// Takes ownership of the items.
fn lsp_comp_show(a: *app, items: []lsp::item) void = {
	const l = &a.l;
	lsp_comp_drop(l);
	free(l.comp_all);
	l.comp_all = items;
	l.comp_sel = 0;
	l.comp_cur = cur(a).ed.cur;
	lsp_comp_filter(a);
	l.comp_open = len(l.comp_view) > 0;
};

fn lower_byte(c: u8) u8 = if (c >= 65 && c <= 90) c + 32 else c;

fn has_prefix_nocase(s: str, p: []u8) bool = {
	const sb = strings::toutf8(s);
	if (len(sb) < len(p)) return false;
	for (let i = 0z; i < len(p); i += 1) {
		if (lower_byte(sb[i]) != lower_byte(p[i])) return false;
	};
	return true;
};

fn contains_nocase(s: str, p: []u8) bool = {
	const sb = strings::toutf8(s);
	if (len(p) == 0) return true;
	if (len(sb) < len(p)) return false;
	for (let i = 0z; i + len(p) <= len(sb); i += 1) {
		let ok = true;
		for (let j = 0z; j < len(p); j += 1) {
			if (lower_byte(sb[i + j]) != lower_byte(p[j])) {
				ok = false;
				break;
			};
		};
		if (ok) return true;
	};
	return false;
};

fn lsp_comp_filter(a: *app) void = {
	const l = &a.l;
	const ed = &cur(a).ed;
	delete(l.comp_view[..]);
	let prefix: []u8 = [];
	defer free(prefix);
	buffer::slice_into(&ed.buf, l.comp_anchor, ed.cur, &prefix);
	for (let i = 0z; i < len(l.comp_all); i += 1) {
		if (has_prefix_nocase(l.comp_all[i].label, prefix)) append(l.comp_view, i)!;
	};
	if (len(prefix) >= 2) {
		for (let i = 0z; i < len(l.comp_all); i += 1) {
			if (!has_prefix_nocase(l.comp_all[i].label, prefix)
					&& contains_nocase(l.comp_all[i].label, prefix)) {
				append(l.comp_view, i)!;
			};
		};
	};
	if (len(l.comp_view) > 80) {
		delete(l.comp_view[80..]);
	};
	if (l.comp_sel >= len(l.comp_view)) l.comp_sel = 0;
};

// The list narrows as you type and goes away when you leave the word.
fn lsp_comp_follow(a: *app) void = {
	const l = &a.l;
	const ed = &cur(a).ed;
	if (ed.cur == l.comp_cur) return;
	l.comp_cur = ed.cur;
	if (ed.cur < l.comp_anchor) {
		lsp_comp_close(a);
		return;
	};
	let seg: []u8 = [];
	defer free(seg);
	buffer::slice_into(&ed.buf, l.comp_anchor, ed.cur, &seg);
	for (let c .. seg) {
		if (!is_word(c)) {
			lsp_comp_close(a);
			return;
		};
	};
	lsp_comp_filter(a);
	if (len(l.comp_view) == 0) lsp_comp_close(a);
};

fn lsp_comp_accept(a: *app) void = {
	const l = &a.l;
	if (l.comp_sel >= len(l.comp_view)) return;
	const text = strings::dup(l.comp_all[l.comp_view[l.comp_sel]].text)!;
	defer free(text);
	const ed = &cur(a).ed;
	editor::set_selection(ed, l.comp_anchor, ed.cur);
	editor::insert_text(ed, strings::toutf8(text));
	lsp_comp_close(a);
};

// Keys while the list is open; true when consumed.
fn lsp_key(a: *app, k: key_event) bool = {
	const l = &a.l;
	if (!l.comp_open) return false;
	if ((k.mods & KMOD_CTRL) != 0) return false;
	switch (k.key) {
	case SDLK_DOWN =>
		l.comp_sel = (l.comp_sel + 1) % len(l.comp_view);
		return true;
	case SDLK_UP =>
		l.comp_sel = if (l.comp_sel == 0) len(l.comp_view) - 1 else l.comp_sel - 1;
		return true;
	case SDLK_RETURN, SDLK_TAB =>
		lsp_comp_accept(a);
		return true;
	case SDLK_ESCAPE =>
		lsp_comp_close(a);
		return true;
	case SDLK_LEFT, SDLK_RIGHT, SDLK_HOME, SDLK_END, SDLK_PAGEUP, SDLK_PAGEDOWN =>
		lsp_comp_close(a);
		return false;
	case => return false;
	};
};

// ---- save / close ----

fn lsp_saved(a: *app, d: *doc) void = {
	if (!a.l.on) return;
	match (find_ldoc(&a.l, d.path)) {
	case let i: size =>
		match (client_of(a, a.l.docs[i].lang)) {
		case let c: *lclient =>
			if (a.l.docs[i].serial != d.ed.last.serial) send_change(c, &a.l.docs[i], &d.ed);
			lsp::save(&c.c, d.path);
		case void => void;
		};
	case void => void;
	};
};

fn lsp_closed(a: *app, path: str) void = {
	if (len(path) == 0) return;
	match (find_ldoc(&a.l, path)) {
	case let i: size =>
		match (client_of(a, a.l.docs[i].lang)) {
		case let c: *lclient => lsp::close(&c.c, path);
		case void => void;
		};
		free(a.l.docs[i].path);
		free(a.l.docs[i].lang);
		delete(a.l.docs[i]);
	case void => void;
	};
};

// ---- drawing ----

fn wrap_lines(text: str, width: size, max: size) []str = {
	let out: []str = [];
	let it = strings::tokenize(text, "\n");
	for (true) {
		const raw = match (strings::next_token(&it)) {
		case let s: str => yield s;
		case done => break;
		};
		const line = strings::trim(raw);
		if (strings::hasprefix(line, "```")) continue;
		if (len(line) == 0 && (len(out) == 0 || len(out[len(out) - 1]) == 0)) continue;
		let rest = raw;
		for (len(strings::toutf8(rest)) > width) {
			// cut at a space when there is one, otherwise hard
			let cut = width;
			const bytes = strings::toutf8(rest);
			for (let i = width; i > width / 2; i -= 1) {
				if (bytes[i] == ' ') {
					cut = i;
					break;
				};
			};
			for (cut > 0 && (bytes[cut] & 0xc0) == 0x80) cut -= 1;
			append(out, strings::dup(strings::fromutf8(bytes[..cut])!)!)!;
			rest = strings::trim(strings::fromutf8(bytes[cut..])!);
			if (len(out) >= max) return out;
		};
		append(out, strings::dup(rest)!)!;
		if (len(out) >= max) return out;
	};
	return out;
};

fn draw_popup(a: *app, cv: *canvas, th: *theme::theme, lines: []str, x0: f32, y0: f32, err: bool) void = {
	const s = cv.scale;
	const pad = 10.0f32 * s;
	let w = 0.0f32;
	for (let ln .. lines) {
		const tw = text_w(&a.u, cv, ln);
		if (tw > w) w = tw;
	};
	w += pad * 2.0f32;
	const h = (len(lines): f32) * cv.lh + pad * 1.4f32;
	let x = x0;
	let y = y0;
	if (x + w > cv.w - 8.0f32 * s) x = cv.w - w - 8.0f32 * s;
	if (x < 8.0f32 * s) x = 8.0f32 * s;
	if (y + h > cv.h - STATUS_H * s - 4.0f32 * s) y = y0 - h - 28.0f32 * s;
	rrect(&a.u, cv.ren, x, y, w, h, 9.0f32 * s, panel_color(th, 0.12f32), 0.98f32);
	if (err) {
		fill(cv.ren, x + 6.0f32 * s, y + 8.0f32 * s, 2.0f32 * s, h - 16.0f32 * s, sev_color(1), 0.9f32);
	};
	let ty = y + pad * 0.7f32;
	for (let ln .. lines) {
		draw_text(&a.u, cv, ln, x + pad, ty, th.fg, 1.0f32);
		ty += cv.lh;
	};
};

fn lsp_draw(a: *app, cv: *canvas, th: *theme::theme) void = {
	const l = &a.l;
	if (!l.on || a.u.prompt || a.u.about || a.gv.active) return;
	const s = cv.scale;

	if (l.comp_open && len(l.comp_view) > 0) {
		const ecv = &a.ecv;
		const gx = ecv.ox + left_pad(ecv, buffer::line_count(&cur(a).ed.buf)) - a.v.scroll_x + a.v.goal.x;
		const gy = ecv.oy + a.v.pad_y * ecv.scale - a.v.scroll_y + a.v.goal.y;
		const rows = if (len(l.comp_view) > 9) 9z else len(l.comp_view);
		const rh = cv.lh + 4.0f32 * s;
		let top = 0z;
		if (l.comp_sel >= rows) top = l.comp_sel + 1 - rows;
		let w = 160.0f32 * s;
		for (let i = 0z; i < rows; i += 1) {
			const it = &l.comp_all[l.comp_view[top + i]];
			let tw = text_w(&a.u, cv, it.label) + 40.0f32 * s;
			if (len(it.detail) > 0) {
				tw += text_w(&a.u, cv, it.detail) + 24.0f32 * s;
			};
			if (tw > w) w = tw;
		};
		if (w > 520.0f32 * s) w = 520.0f32 * s;
		const h = (rows: f32) * rh + 8.0f32 * s;
		let x = gx - 6.0f32 * s;
		let y = gy + ecv.lh + 4.0f32 * s;
		if (x + w > cv.w - 8.0f32 * s) x = cv.w - w - 8.0f32 * s;
		if (y + h > cv.h - STATUS_H * s - 4.0f32 * s) y = gy - h - 4.0f32 * s;
		rrect(&a.u, cv.ren, x, y, w, h, 9.0f32 * s, panel_color(th, 0.12f32), 0.98f32);
		for (let i = 0z; i < rows; i += 1) {
			const idx = top + i;
			const it = &l.comp_all[l.comp_view[idx]];
			const ry = y + 4.0f32 * s + (i: f32) * rh;
			if (idx == l.comp_sel) {
				rrect(&a.u, cv.ren, x + 4.0f32 * s, ry, w - 8.0f32 * s, rh, 6.0f32 * s, th.accent, 0.28f32);
			};
			draw_text(&a.u, cv, it.label, x + 12.0f32 * s, ry + 2.0f32 * s, th.fg, 1.0f32);
			if (len(it.detail) > 0) {
				const dw = text_w(&a.u, cv, it.detail);
				const room = w - text_w(&a.u, cv, it.label) - 40.0f32 * s;
				if (dw < room) {
					draw_text(&a.u, cv, it.detail, x + w - dw - 12.0f32 * s, ry + 2.0f32 * s,
						mix(th.fg, th.bg, 0.45f32), 1.0f32);
				};
			};
		};
		return;
	};

	if (len(l.hov_diag) == 0 && len(l.hov_text) == 0) return;
	let lines: []str = [];
	defer {
		for (let ln .. lines) free(ln);
		free(lines);
	};
	if (len(l.hov_diag) > 0) {
		const ds = wrap_lines(l.hov_diag, 90, 8);
		for (let ln .. ds) append(lines, ln)!;
		free(ds);
		if (len(l.hov_text) > 0) append(lines, strings::dup("")!)!;
	};
	if (len(l.hov_text) > 0) {
		const hs = wrap_lines(l.hov_text, 90, 14);
		for (let ln .. hs) append(lines, ln)!;
		free(hs);
	};
	draw_popup(a, cv, th, lines, l.hov_px, l.hov_py + 20.0f32 * s, len(l.hov_diag) > 0);
};

// ---- installing servers ----

fn server_override(l: *lstate, lang: str) str = {
	let cmd = "";
	for (let o .. l.overrides) if (o.lang == lang) cmd = o.cmd;
	return cmd;
};

// "lsp.rust =" with nothing after it
fn server_off(l: *lstate, lang: str) bool = {
	for (let o .. l.overrides) if (o.lang == lang && len(o.cmd) == 0) return true;
	return false;
};

// Forget which servers were missing, one may have been installed since.
fn lsp_retry(l: *lstate) void = {
	for (let s .. l.skip) free(s);
	delete(l.skip[..]);
};

fn open_server_list(a: *app) void = {
	const l = &a.l;
	lsp_retry(l);
	const distro = lsp::detect_distro();
	let items: []str = [];
	for (let e .. lsp::LANGUAGES) {
		const found = lsp::installed(e.id, server_override(l, e.id));
		const cmd = lsp::install_command(e.id, distro);
		if (server_off(l, e.id)) {
			append(items, server_row(e.name, "off", "by the config"))!;
		} else if (len(found) > 0) {
			append(items, server_row(e.name, "installed", found))!;
		} else {
			append(items, server_row(e.name, "not found", cmd))!;
		};
	};
	append(items, server_row("Hare", "installed", "built in"))!;
	ui_open_list(&a.u, action::LSP_LIST, "Language servers",
		"Enter types the install command; you run it", items);
};

fn server_row(name: str, state: str, detail: str) str = {
	const spaces = "           ";
	return fmt::asprintf("{}{}{}{}{}", name, strings::sub(spaces, 0, 9 - len(name)),
		state, strings::sub(spaces, 0, 11 - len(state)), detail)!;
};

fn server_pick(a: *app, at: size) void = {
	const l = &a.l;
	if (at >= len(lsp::LANGUAGES)) return; // the Hare row
	const e = lsp::LANGUAGES[at];
	if (server_off(l, e.id)) {
		say(a, "Turned off by an lsp. line in the config");
		return;
	};
	if (len(lsp::installed(e.id, server_override(l, e.id))) > 0) {
		say(a, "Already installed");
		return;
	};
	const cmd = lsp::install_command(e.id, lsp::detect_distro());
	if (len(cmd) == 0) {
		say(a, "No package known for this system, see the server's site");
		return;
	};
	l.wanted = e.id;
	l.wanted_at = sdl_get_ticks();
	tpanel_type(a, cmd);
};
