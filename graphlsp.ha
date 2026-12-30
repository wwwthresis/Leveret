// Checks the links of the graph with a language server that is already running.
// Links start as guesses by name; an answer replaces the users of one symbol with the real ones.

use buffer;
use graph;
use lsp;
use os;
use strings;

// kept apart from the tokens of hover, jump and completion
def VERIFY_FIRST_TOKEN: u64 = 1u64 << 62;
def VERIFY_TIMEOUT_MS: u64 = 10000;
def VERIFY_RETRY_MS: u64 = 15000;
def VERIFY_RETRIES: uint = 3;

type verify = struct {
	token: u64,
	// 0 when nothing is being asked
	sent_at: u64,
	// the symbol asked about, by name because indexes move on edits
	path: str,
	name: str,
	line: size,
	// a file opened on the server only to ask about its symbols
	temp: str,
	temp_lang: str,
	cursor: size,
	passes: uint,
	retry_at: u64,
	// for the status chip
	known: size,
	total: size,
	// clangd without a compile database only sees one file
	c_ok: bool,
	c_checked: bool,
};

fn verify_new() verify = verify {
	token = VERIFY_FIRST_TOKEN,
	sent_at = 0,
	path = "",
	name = "",
	line = 0,
	temp = "",
	temp_lang = "",
	cursor = 0,
	passes = 0,
	retry_at = 0,
	known = 0,
	total = 0,
	c_ok = false,
	c_checked = false,
};

fn verify_finish(v: *verify) void = {
	drop(v.path);
	drop(v.name);
	drop(v.temp);
	drop(v.temp_lang);
};

// a new graph: forget the question in flight and start over
fn verify_reset(a: *app) void = {
	verify_close(a);
	const v = &a.gv.vf;
	v.sent_at = 0;
	v.cursor = 0;
	v.passes = 0;
	v.retry_at = 0;
	v.known = 0;
	v.total = 0;
	v.c_checked = false;
};

fn has_compile_db(root: str) bool = {
	const names: [_]str = ["/compile_commands.json", "/compile_flags.txt", "/build/compile_commands.json"];
	for (let n .. names) {
		const p = strings::concat(root, n)!;
		defer free(p);
		if (os::exists(p)) return true;
	};
	return false;
};

// never starts a server: that is left to opening a file, as before
fn ready_client(a: *app, lang: str) (*lclient | void) = {
	if ((lang == "c" || lang == "cpp") && !a.gv.vf.c_ok) return;
	for (let c .. a.l.clients) {
		if (c.lang == lang && c.c.ready && !c.c.dead) return c;
	};
};

fn askable(a: *app, i: size) bool = {
	const gv = &a.gv;
	const n = &gv.g.nodes[i];
	return n.checked == graph::CHECK_GUESS
		&& ready_client(a, lsp::language_id(gv.g.files[n.file].path)) is *lclient;
};

// the selected symbol and what it uses come first
fn verify_pick(a: *app) (size | void) = {
	const gv = &a.gv;
	if (gv.has_sel) {
		if (askable(a, gv.sel)) return gv.sel;
		for (let e .. graph::links_of(&gv.g, gv.sel)) {
			const ed = gv.g.edges[e];
			if (ed.from == gv.sel && askable(a, ed.to)) return ed.to;
		};
	};
	const n = len(gv.g.nodes);
	for (let k = 0z; k < n; k += 1) {
		const i = (gv.vf.cursor + k) % n;
		if (askable(a, i)) {
			gv.vf.cursor = i + 1;
			return i;
		};
	};
};

fn verify_count(a: *app) void = {
	const gv = &a.gv;
	gv.vf.known = 0;
	gv.vf.total = 0;
	for (let i = 0z; i < len(gv.g.nodes); i += 1) {
		const n = &gv.g.nodes[i];
		if (ready_client(a, lsp::language_id(gv.g.files[n.file].path)) is void) continue;
		gv.vf.total += 1;
		if (n.checked == graph::CHECK_KNOWN) gv.vf.known += 1;
	};
};

fn verify_send(a: *app, i: size) void = {
	const gv = &a.gv;
	const v = &gv.vf;
	const nd = &gv.g.nodes[i];
	const f = &gv.g.files[nd.file];
	const lang = lsp::language_id(f.path);
	const c = match (ready_client(a, lang)) {
	case let c: *lclient => yield c;
	case void => return;
	};

	if (v.temp != f.path) verify_close(a);
	const di = find_doc(a, f.path);
	match (find_ldoc(&a.l, f.path)) {
	case let k: size =>
		if (di < len(a.docs) && a.l.docs[k].serial != a.docs[di].ed.last.serial) {
			send_change(c, &a.l.docs[k], &a.docs[di].ed);
		};
	case void =>
		// else it is still open from the previous question
		if (v.temp != f.path) {
			if (di < len(a.docs)) {
				const text = buffer::to_bytes(&a.docs[di].ed.buf);
				defer free(text);
				lsp::open(&c.c, f.path, text);
			} else {
				lsp::open(&c.c, f.path, f.src);
			};
			v.temp = strings::dup(f.path)!;
			v.temp_lang = strings::dup(lang)!;
		};
	};

	let line = nd.line;
	for (line + 1 < len(f.starts) && f.starts[line + 1] <= nd.name_at) line += 1;
	const ls = f.starts[line];
	const col = lsp::utf16_col(f.src[ls..nd.name_at], nd.name_at - ls);

	drop(v.path);
	drop(v.name);
	v.path = strings::dup(f.path)!;
	v.name = strings::dup(nd.name)!;
	v.line = nd.line;
	v.token += 1;
	v.sent_at = sdl_get_ticks();
	lsp::references_at(&c.c, f.path, line: uint, col, v.token);
};

fn verify_done(a: *app) void = {
	a.gv.vf.sent_at = 0;
	verify_count(a);
};

fn verify_forget(v: *verify) void = {
	drop(v.temp);
	drop(v.temp_lang);
	v.temp = "";
	v.temp_lang = "";
};

fn verify_close(a: *app) void = {
	const v = &a.gv.vf;
	if (len(v.temp) == 0) return;
	if (find_ldoc(&a.l, v.temp) is void) {
		for (let c .. a.l.clients) {
			if (c.lang == v.temp_lang) lsp::close(&c.c, v.temp);
		};
	};
	verify_forget(v);
};

// the editor is about to open this file on the server itself
fn verify_release(a: *app, path: str) void = {
	if (a.gv.vf.temp == path) verify_close(a);
};

fn asked_node(gv: *gview) (size | void) = {
	for (let i = 0z; i < len(gv.g.nodes); i += 1) {
		const n = &gv.g.nodes[i];
		if (n.line == gv.vf.line && n.name == gv.vf.name && gv.g.files[n.file].path == gv.vf.path) {
			return i;
		};
	};
};

fn verify_answer(a: *app, r: lsp::references) void = {
	defer lsp::finish_event(r);
	const gv = &a.gv;
	if (gv.vf.sent_at == 0 || r.token != gv.vf.token) return;
	defer verify_done(a);
	const target = match (asked_node(gv)) {
	case let i: size => yield i;
	case void => return;
	};

	let users: []size = [];
	defer free(users);
	for (let p .. r.places) {
		const fi = match (graph::find_file(&gv.g, p.path)) {
		case let i: size => yield i;
		case void => continue;
		};
		// the declaration itself
		if (fi == gv.g.nodes[target].file && p.line: size == gv.g.nodes[target].line) continue;
		match (graph::node_at(&gv.g, fi, p.line: size)) {
		case let u: size => append(users, u)!;
		case void => void;
		};
	};

	let guessed = false;
	for (let e .. graph::links_of(&gv.g, target)) {
		if (gv.g.edges[e].to == target) guessed = true;
	};
	// a server that is still indexing says "no users": do not believe it the first time
	if (len(r.places) == 0 || len(users) == 0 && guessed && gv.vf.passes == 0) {
		gv.g.nodes[target].checked = graph::CHECK_NO_ANSWER;
		return;
	};
	graph::set_users(&gv.g, target, users);
	if (gv.g.focused) graph::refresh(&gv.g);
};

// Once per frame. Returns how soon to be called again, 0 when there is nothing to do.
fn verify_tick(a: *app) u32 = {
	const gv = &a.gv;
	const v = &gv.vf;
	const now = sdl_get_ticks();
	if (v.sent_at != 0) {
		if (now - v.sent_at < VERIFY_TIMEOUT_MS) return 30;
		match (asked_node(gv)) {
		case let i: size => gv.g.nodes[i].checked = graph::CHECK_NO_ANSWER;
		case void => void;
		};
		verify_done(a);
	};
	if (!gv.active || !gv.built || !a.l.on || gv.editing || len(a.l.clients) == 0) {
		// the file may change before we come back to it
		verify_close(a);
		return 0;
	};
	if (!v.c_checked) {
		v.c_checked = true;
		v.c_ok = len(gv.root) > 0 && has_compile_db(gv.root);
	};
	match (verify_pick(a)) {
	case let i: size =>
		verify_send(a, i);
		return 30;
	case void =>
		verify_close(a);
	};

	// ask again later about those that got nothing
	if (v.passes >= VERIFY_RETRIES) return 0;
	let unanswered = false;
	for (let n .. gv.g.nodes) {
		if (n.checked == graph::CHECK_NO_ANSWER) unanswered = true;
	};
	if (!unanswered) return 0;
	if (v.retry_at == 0) v.retry_at = now + VERIFY_RETRY_MS;
	if (now < v.retry_at) return 1000;
	for (let i = 0z; i < len(gv.g.nodes); i += 1) {
		if (gv.g.nodes[i].checked == graph::CHECK_NO_ANSWER) {
			gv.g.nodes[i].checked = graph::CHECK_GUESS;
		};
	};
	v.passes += 1;
	v.retry_at = 0;
	return 30;
};
