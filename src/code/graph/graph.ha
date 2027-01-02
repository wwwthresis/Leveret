// graph: a code map.

use bytes;
use paths;
use math;
use sort;
use strings;
use syntax;
use time;

// Limits that keep huge projects from freezing the editor.
export def MAX_NODES: size = 20000;
def MAX_BODY_LINES: size = 4000;
def MAX_HEADER_LINES: size = 8;

export type nkind = enum u8 {
	FN,
	TYPE,
};

export type node = struct {
	name: str,
	kind: nkind,
	// Index into graph.files.
	file: size,
	// First and last line of the symbol (0-based, inclusive).
	line: size,
	end_line: size,
	// Byte range of the symbol in the file: start of the first line .. end of the last line.
	start: size,
	end: size,
	// Byte offset of the name inside the file.
	name_at: size,
	// Layout: center and velocity in world units, card size.
	x: f32,
	y: f32,
	vx: f32,
	vy: f32,
	w: f32,
	h: f32,
	pinned: bool,
	placed: bool,
	// Not part of the current view (outside the focus neighbourhood or filtered out):
	// skipped by the layout and not drawn.
	hidden: bool,
	// Filtered out by the filters.
	off: bool,
	// A test (by name, attribute or file name).
	test: bool,
	// Number of edges that touch the node.
	deg: size,
	// Who uses it: CHECK_GUESS, CHECK_KNOWN or CHECK_NO_ANSWER.
	checked: u8,
};

// Incoming links guessed by name, confirmed by a language server, or asked without an answer.
export def CHECK_GUESS: u8 = 0;
export def CHECK_KNOWN: u8 = 1;
export def CHECK_NO_ANSWER: u8 = 2;

export type edge = struct {
	// The user (caller) and the used (callee) node.
	from: size,
	to: size,
};

export type source = struct {
	path: str,
	src: []u8,
	// Syntax kind of every byte (comments and strings are ignored when searching).
	mask: []u8,
	// Byte offset of every line.
	starts: []size,
	lang: *const syntax::lang,
	// Center of the file's frame (kept while cards are packed again) and its folder group.
	cx: f32,
	cy: f32,
	group: size,
};

export type graph = struct {
	nodes: []node,
	edges: []edge,
	files: []source,
	// Layout energy: set to 1 by any change, decays to 0 when the layout settles.
	alpha: f32,
	// A file held by the mouse (not moved by the simulation).
	holding: bool,
	held: size,
	// Some frames overlapped in the last step (the layout is not finished).
	overlap: bool,
	// Focus mode: only the neighbourhood of one symbol (by file and name, it survives re-indexing).
	focused: bool,
	has_focus: bool,
	focus_file: str,
	focus_name: str,
	// How many links away from the focused symbol are shown, and in which direction:
	// 0 = both ways, 1 = what it uses, 2 = what uses it.
	depth: size,
	dir: u8,
	// Filters.
	hide_tests: bool,
	// 0 = everything, 1 = only functions, 2 = only types.
	kinds: u8,
	// Wanted width / height of the whole picture (set from the window).
	aspect: f32,
	// Layout of the files: tidy rows per folder (true) or pulled together by their links (false).
	by_folders: bool,
	// Folder names of the file groups (index = source.group).
	group_names: []str,
	// Files that link to each other (with how many links), for the pull between frames.
	pairs: []filepair,
	// Frames ordered by their left edge; stays almost sorted between steps.
	order: []size,
	// Links of every node (indices into edges): adj[adj_at[i]..adj_at[i + 1]].
	adj: []size,
	adj_at: []size,
	// Links between shown files by direction (sorted), and the number of shown links.
	flinks: []filelink,
	links: size,
};

export type filepair = struct {
	a: size,
	b: size,
	w: f32,
};

export type filelink = struct {
	from: size,
	to: size,
	w: f32,
};

export fn new() graph = graph {
	nodes = [],
	edges = [],
	files = [],
	alpha = 1.0f32,
	holding = false,
	held = 0,
	overlap = false,
	focused = false,
	has_focus = false,
	focus_file = "",
	focus_name = "",
	depth = 1,
	dir = 0,
	hide_tests = false,
	kinds = 0,
	by_folders = true,
	aspect = 1.6f32,
	group_names = [],
	pairs = [],
	order = [],
	adj = [],
	adj_at = [],
	flinks = [],
	links = 0,
};

fn free_source(s: *source) void = {
	free(s.path);
	free(s.src);
	free(s.mask);
	free(s.starts);
};

export fn finish(g: *graph) void = {
	for (let i = 0z; i < len(g.nodes); i += 1) {
		free(g.nodes[i].name);
	};
	free(g.nodes);
	free(g.edges);
	for (let i = 0z; i < len(g.group_names); i += 1) {
		free(g.group_names[i]);
	};
	free(g.group_names);
	if (len(g.focus_file) > 0) {
		free(g.focus_file);
		free(g.focus_name);
	};
	for (let i = 0z; i < len(g.files); i += 1) {
		free_source(&g.files[i]);
	};
	free(g.files);
	free(g.pairs);
	free(g.order);
	free(g.adj);
	free(g.adj_at);
	free(g.flinks);
};

// ---- characters ----

fn is_start(c: u8) bool = ((c | 32) >= 97 && (c | 32) <= 122) || c == 95 || c == 36 || c >= 128;

fn is_ident(c: u8) bool = is_start(c) || (c >= 48 && c <= 57);

fn is_code(mask: []u8, i: size) bool = {
	const k = mask[i];
	return k != (syntax::kind::COMMENT: u8) && k != (syntax::kind::STRING: u8)
		&& k != (syntax::kind::ESCAPE: u8);
};

// ---- per-file preparation ----

fn build_mask(l: *const syntax::lang, src: []u8, starts: []size) []u8 = {
	if (len(src) == 0) {
		return [];
	};
	let mask: []u8 = alloc([0u8...], len(src))!;
	let spans: []syntax::span = [];
	defer free(spans);
	let st: syntax::state = 0;
	for (let i = 0z; i < len(starts); i += 1) {
		const ls = starts[i];
		let le = len(src);
		if (i + 1 < len(starts)) {
			le = starts[i + 1] - 1;
		};
		st = syntax::highlight_line(l, st, src[ls..le], &spans);
		for (let j = 0z; j < len(spans); j += 1) {
			for (let k = spans[j].start; k < spans[j].end; k += 1) {
				mask[ls + k] = spans[j].kind: u8;
			};
		};
	};
	return mask;
};

fn line_starts(src: []u8) []size = {
	let out: []size = [];
	append(out, 0z)!;
	for (let i = 0z; i < len(src); i += 1) {
		if (src[i] == 10) {
			append(out, i + 1)!;
		};
	};
	return out;
};

fn line_end(f: *source, i: size) size = {
	if (i + 1 < len(f.starts)) {
		return f.starts[i + 1] - 1;
	};
	return len(f.src);
};

// Line that contains byte offset pos.
fn line_at(f: *source, pos: size) size = {
	let lo = 0z;
	let hi = len(f.starts);
	for (hi - lo > 1) {
		const mid = (lo + hi) / 2;
		if (f.starts[mid] <= pos) {
			lo = mid;
		} else {
			hi = mid;
		};
	};
	return lo;
};

fn is_blank_line(f: *source, i: size) bool = {
	const le = line_end(f, i);
	for (let p = f.starts[i]; p < le; p += 1) {
		if (f.src[p] != 32 && f.src[p] != 9 && f.src[p] != 13) {
			return false;
		};
	};
	return true;
};

// Indentation width of a line (a tab counts as 4).
fn indent_of(f: *source, i: size) size = {
	let w = 0z;
	const le = line_end(f, i);
	for (let p = f.starts[i]; p < le; p += 1) {
		if (f.src[p] == 32) {
			w += 1;
		} else if (f.src[p] == 9) {
			w += 4;
		} else {
			break;
		};
	};
	return w;
};

// ---- finding definitions ----

fn skip_ws(src: []u8, p: size, le: size) size = {
	let q = p;
	for (q < le && (src[q] == 32 || src[q] == 9)) {
		q += 1;
	};
	return q;
};

fn ident_at(f: *source, p: size, le: size) ((size, size) | void) = {
	if (p < le && is_start(f.src[p]) && is_code(f.mask, p)) {
		let q = p;
		for (q < le && is_ident(f.src[q])) {
			q += 1;
		};
		return (p, q);
	};
	return;
};

fn word(f: *source, a: size, b: size) str = strings::fromutf8_unsafe(f.src[a..b]);

fn is_modifier(w: str) bool = {
	switch (w) {
	case "pub", "export", "public", "private", "protected", "static", "async", "unsafe",
		"extern", "inline", "final", "abstract", "default", "override", "virtual",
		"open", "internal", "suspend", "local", "typedef", "const", "sealed" =>
		return true;
	case =>
		return false;
	};
};

fn is_control(w: str) bool = {
	switch (w) {
	case "if", "for", "while", "switch", "return", "sizeof", "catch", "else", "do",
		"defined", "case", "new", "throw", "delete" =>
		return true;
	case =>
		return false;
	};
};

fn fn_keyword(lang: str, kw: str) bool = {
	switch (lang) {
	case "Hare", "Rust" =>
		return kw == "fn";
	case "Go" =>
		return kw == "func";
	case "Python" =>
		return kw == "def";
	case "JavaScript", "TypeScript", "Lua", "Shell" =>
		return kw == "function";
	case =>
		return false;
	};
};

fn type_keyword(lang: str, kw: str) bool = {
	switch (lang) {
	case "Hare", "Go" =>
		return kw == "type";
	case "Rust" =>
		return kw == "struct" || kw == "enum" || kw == "trait" || kw == "union";
	case "Python", "JavaScript" =>
		return kw == "class";
	case "TypeScript" =>
		return kw == "class" || kw == "interface" || kw == "enum" || kw == "type";
	case "Java" =>
		return kw == "class" || kw == "interface" || kw == "enum";
	case "C" =>
		return kw == "struct" || kw == "enum" || kw == "union";
	case "C++" =>
		return kw == "struct" || kw == "enum" || kw == "union" || kw == "class";
	case =>
		return false;
	};
};

fn c_family(lang: str) bool = lang == "C" || lang == "C++" || lang == "Java";

fn indent_based(lang: str) bool = lang == "Python" || lang == "Lua";

// Does the line have a code '{', or does the next non-blank line start with one?
fn opens_block(f: *source, i: size) bool = {
	const ls = f.starts[i];
	const le = line_end(f, i);
	for (let p = ls; p < le; p += 1) {
		if (f.src[p] == 123 && is_code(f.mask, p)) {
			return true;
		};
	};
	let j = i + 1;
	for (j < len(f.starts) && j < i + 4 && is_blank_line(f, j)) {
		j += 1;
	};
	if (j < len(f.starts)) {
		const p = skip_ws(f.src, f.starts[j], line_end(f, j));
		return p < line_end(f, j) && f.src[p] == 123;
	};
	return false;
};

type found = struct {
	at: size,
	end: size,
	kind: nkind,
};

// Recognizes a definition on line i.
fn parse_def(f: *source, i: size) (found | void) = {
	const lang = syntax::name(f.lang);
	const ls = f.starts[i];
	const le = line_end(f, i);
	let p = skip_ws(f.src, ls, le);
	if (p >= le) {
		return;
	};

	// Shell: "name() {"
	if (lang == "Shell") {
		match (ident_at(f, p, le)) {
		case let t: (size, size) =>
			if (word(f, t.0, t.1) != "function") {
				const q = skip_ws(f.src, t.1, le);
				if (q + 1 < le && f.src[q] == 40 && f.src[q + 1] == 41) {
					return found { at = t.0, end = t.1, kind = nkind::FN };
				};
			};
		case void => void;
		};
	};

	// Skip modifiers and attributes (pub, export, async, @test ...).
	let tok: (size, size) = (0, 0);
	let seen = false;
	for (true) {
		if (p < le && f.src[p] == 64 && is_code(f.mask, p)) {
			p += 1;
			match (ident_at(f, p, le)) {
			case let t: (size, size) =>
				p = skip_ws(f.src, t.1, le);
			case void =>
				return;
			};
			continue;
		};
		match (ident_at(f, p, le)) {
		case let t: (size, size) =>
			tok = t;
			seen = true;
		case void =>
			return;
		};
		const w = word(f, tok.0, tok.1);

		// JS/TS: const name = (...) => ... / function ...
		if ((lang == "JavaScript" || lang == "TypeScript") && (w == "const" || w == "let" || w == "var")) {
			return parse_arrow(f, tok.1, le);
		};
		if (is_modifier(w)) {
			p = skip_ws(f.src, tok.1, le);
			if (w == "pub" && p < le && f.src[p] == 40) {
				for (p < le && f.src[p] != 41) {
					p += 1;
				};
				p = skip_ws(f.src, p + 1, le);
			};
			continue;
		};
		break;
	};
	if (!seen) {
		return;
	};
	const kw = word(f, tok.0, tok.1);

	if (fn_keyword(lang, kw) || type_keyword(lang, kw)) {
		let q = skip_ws(f.src, tok.1, le);
		if (lang == "Go" && kw == "func" && q < le && f.src[q] == 40) {
			// Receiver: func (r *T) name(...)
			for (q < le && f.src[q] != 41) {
				q += 1;
			};
			q = skip_ws(f.src, q + 1, le);
		};
		if (q < le && f.src[q] == 42 && lang == "JavaScript") {
			q = skip_ws(f.src, q + 1, le);
		};
		match (ident_at(f, q, le)) {
		case let t: (size, size) =>
			let e = t.1;
			if (lang == "Lua") {
				for (e + 1 < le && (f.src[e] == 46 || f.src[e] == 58) && is_start(f.src[e + 1])) {
					e += 1;
					for (e < le && is_ident(f.src[e])) {
						e += 1;
					};
				};
			};
			const kind = if (fn_keyword(lang, kw)) nkind::FN else nkind::TYPE;
			// In C-like languages "struct x y;" is a variable, not a definition.
			if (kind == nkind::TYPE && c_family(lang) && !opens_block(f, i)) {
				return;
			};
			return found { at = t.0, end = e, kind = kind };
		case void =>
			return;
		};
	};

	if (c_family(lang)) {
		return parse_c_function(f, i, ls, le);
	};
	return;
};

// const name = (a, b) => ...; const name = function ...; const name = x => ...
fn parse_arrow(f: *source, after_kw: size, le: size) (found | void) = {
	let p = skip_ws(f.src, after_kw, le);
	const name = match (ident_at(f, p, le)) {
	case let t: (size, size) =>
		yield t;
	case void =>
		return;
	};
	p = skip_ws(f.src, name.1, le);
	// Optional type annotation up to '='.
	for (p < le && f.src[p] != 61) {
		p += 1;
	};
	if (p >= le) {
		return;
	};
	p = skip_ws(f.src, p + 1, le);
	match (ident_at(f, p, le)) {
	case let t: (size, size) =>
		const w = word(f, t.0, t.1);
		if (w == "async") {
			p = skip_ws(f.src, t.1, le);
		} else if (w == "function") {
			return found { at = name.0, end = name.1, kind = nkind::FN };
		} else {
			// x => ...
			const q = skip_ws(f.src, t.1, le);
			if (q + 1 < le && f.src[q] == 61 && f.src[q + 1] == 62) {
				return found { at = name.0, end = name.1, kind = nkind::FN };
			};
			return;
		};
	case void => void;
	};
	if (p < le && f.src[p] == 40) {
		let depth = 0z;
		for (p < le) {
			if (f.src[p] == 40) {
				depth += 1;
			} else if (f.src[p] == 41) {
				depth -= 1;
				if (depth == 0) {
					break;
				};
			};
			p += 1;
		};
		const q = skip_ws(f.src, p + 1, le);
		if (q + 1 < le && f.src[q] == 61 && f.src[q + 1] == 62) {
			return found { at = name.0, end = name.1, kind = nkind::FN };
		};
	};
	return;
};

// "int main(int argc, char **argv) {" / "public void run() {"
fn parse_c_function(f: *source, i: size, ls: size, le: size) (found | void) = {
	const p0 = skip_ws(f.src, ls, le);
	if (f.src[p0] == 35 || f.src[p0] == 47 || f.src[p0] == 42 || f.src[p0] == 125) {
		return;
	};
	let paren = le;
	for (let p = p0; p < le; p += 1) {
		if (!is_code(f.mask, p)) {
			continue;
		};
		if (f.src[p] == 61 || f.src[p] == 59) {
			return;
		};
		if (f.src[p] == 40) {
			paren = p;
			break;
		};
	};
	if (paren >= le) {
		return;
	};
	let e = paren;
	for (e > p0 && (f.src[e - 1] == 32 || f.src[e - 1] == 9)) {
		e -= 1;
	};
	let s = e;
	for (s > p0 && is_ident(f.src[s - 1])) {
		s -= 1;
	};
	if (s == e || !is_start(f.src[s])) {
		return;
	};
	if (is_control(word(f, s, e))) {
		return;
	};
	// A return type (or modifiers) must come first.
	let before = false;
	for (let p = p0; p < s; p += 1) {
		if (is_ident(f.src[p])) {
			before = true;
		};
	};
	if (!before) {
		return;
	};
	// The line must not end a statement, and a block must follow.
	let last = le;
	for (last > p0 && (f.src[last - 1] == 32 || f.src[last - 1] == 9 || f.src[last - 1] == 13)) {
		last -= 1;
	};
	if (last > p0 && f.src[last - 1] == 59) {
		return;
	};
	if (!opens_block(f, i)) {
		return;
	};
	return found { at = s, end = e, kind = nkind::FN };
};

// Last line of the symbol that starts on line i (inclusive).
fn block_end(f: *source, i: size, lang: str, from: size) size = {
	if (indent_based(lang)) {
		const base = indent_of(f, i);
		let last = i;
		let j = i + 1;
		for (j < len(f.starts) && j < i + MAX_BODY_LINES) {
			if (is_blank_line(f, j)) {
				j += 1;
				continue;
			};
			const ind = indent_of(f, j);
			if (ind > base) {
				last = j;
				j += 1;
				continue;
			};
			// Lua closes blocks with "end" at the same indentation.
			if (lang == "Lua" && ind == base) {
				const p = skip_ws(f.src, f.starts[j], line_end(f, j));
				if (p + 3 <= line_end(f, j) && word(f, p, p + 3) == "end") {
					last = j;
				};
			};
			break;
		};
		return last;
	};

	// Braces: the first '{' outside parentheses starts the body; a ';' before it ends a
	// declaration or a one-line definition.
	let pd = 0z;
	let depth = 0z;
	let opened = false;
	const limit_line = if (i + MAX_BODY_LINES < len(f.starts)) i + MAX_BODY_LINES else len(f.starts);
	const limit = if (limit_line < len(f.starts)) f.starts[limit_line] else len(f.src);
	for (let p = from; p < limit; p += 1) {
		if (!is_code(f.mask, p)) {
			continue;
		};
		const c = f.src[p];
		if (!opened) {
			if (c == 40 || c == 91) {
				pd += 1;
			} else if (c == 41 || c == 93) {
				if (pd > 0) {
					pd -= 1;
				};
			} else if (c == 59 && pd == 0) {
				return line_at(f, p);
			} else if (c == 123 && pd == 0) {
				opened = true;
				depth = 1;
			};
			// Too many lines without a body: treat it as a one-liner.
			if (!opened && line_at(f, p) > i + MAX_HEADER_LINES) {
				return i;
			};
		} else {
			if (c == 123) {
				depth += 1;
			} else if (c == 125) {
				depth -= 1;
				if (depth == 0) {
					return line_at(f, p);
				};
			};
		};
	};
	return i;
};

// ---- adding files ----

// Finds the symbols of a file and adds the file and its nodes.
export fn add_file(g: *graph, path: str, src: []u8) size = {
	let copy: []u8 = [];
	append(copy, src...)!;
	const lang = syntax::detect(path);
	const starts = line_starts(copy);
	const mask = build_mask(lang, copy, starts);
	append(g.files, source {
		path = strings::dup(path)!,
		src = copy,
		mask = mask,
		starts = starts,
		lang = lang,
		cx = 0.0f32,
		cy = 0.0f32,
		group = 0,
	})!;
	const fi = len(g.files) - 1;
	extract(g, fi);
	return fi;
};

// Is the symbol defined at `line_start` a test?
fn is_test(f: *source, name: str, line_start: size, lang: str) bool = {
	const base = paths::basename(f.path);
	if (strings::hasprefix(base, "test_") || strings::contains(base, "_test.") || strings::contains(base, ".test.")
		|| strings::contains(base, ".spec.") || strings::contains(f.path, "/tests/") || strings::contains(f.path, "/test/")) {
		return true;
	};
	if (strings::hasprefix(name, "test_") || (lang == "Go" && (strings::hasprefix(name, "Test") || strings::hasprefix(name, "Benchmark")))) {
		return true;
	};
	// The attribute is on the same line ("@test fn ...") or on the line before ("#[test]").
	const le = line_end(f, line_at(f, line_start));
	const here = strings::fromutf8_unsafe(f.src[line_start..le]);
	if (strings::contains(here, "@test") || strings::contains(here, "@Test")) {
		return true;
	};
	let p = line_start;
	for (p > 0) {
		// Walk back over blank lines to the end of the previous line with text.
		p -= 1;
		if (f.src[p] != 10 && f.src[p] != 13 && f.src[p] != 32 && f.src[p] != 9) {
			break;
		};
	};
	if (p == 0 && line_start == 0) {
		return false;
	};
	let a = p + 1;
	for (a > 0 && f.src[a - 1] != 10) {
		a -= 1;
	};
	const prev = strings::trim(strings::fromutf8_unsafe(f.src[a..p + 1]));
	return strings::hasprefix(prev, "#[test") || strings::hasprefix(prev, "#[cfg(test") || strings::hasprefix(prev, "#[tokio::test")
		|| strings::hasprefix(prev, "@test") || strings::hasprefix(prev, "@Test");
};

fn extract(g: *graph, fi: size) void = {
	const f = &g.files[fi];
	const lang = syntax::name(f.lang);
	for (let i = 0z; i < len(f.starts); i += 1) {
		if (len(g.nodes) >= MAX_NODES) {
			return;
		};
		const d = match (parse_def(f, i)) {
		case let d: found =>
			yield d;
		case void =>
			continue;
		};
		const last = block_end(f, i, lang, f.starts[i]);
		append(g.nodes, node {
			name = strings::dup(word(f, d.at, d.end))!,
			kind = d.kind,
			file = fi,
			line = i,
			end_line = last,
			start = f.starts[i],
			end = line_end(f, last),
			name_at = d.at,
			x = 0.0f32,
			y = 0.0f32,
			vx = 0.0f32,
			vy = 0.0f32,
			w = 230.0f32,
			h = 90.0f32,
			pinned = false,
			placed = false,
			hidden = false,
			off = false,
			test = is_test(f, word(f, d.at, d.end), f.starts[i], lang),
			deg = 0,
			checked = CHECK_GUESS,
		})!;
	};
};

export fn node_text(g: *graph, i: size) []u8 = {
	const n = &g.nodes[i];
	return g.files[n.file].src[n.start..n.end];
};

// Index of the node with this name in the file with this path.
export fn find_node(g: *graph, path: str, name: str) (size | void) = {
	for (let i = 0z; i < len(g.nodes); i += 1) {
		if (g.nodes[i].name == name && g.files[g.nodes[i].file].path == path) {
			return i;
		};
	};
	return;
};

// Index of the file with this path.
export fn find_file(g: *graph, path: str) (size | void) = {
	for (let i = 0z; i < len(g.files); i += 1) {
		if (g.files[i].path == path) {
			return i;
		};
	};
	return;
};

// Replaces the source of a file (after it was edited).
export fn reindex_file(g: *graph, fi: size, src: []u8) void = {
	// Remember the old positions.
	let old: []node = [];
	defer free(old);
	let kept: []node = [];
	// Where every node goes: the others close the gap, the nodes of the file come last.
	let remap: []size = [];
	defer free(remap);
	let mine: []size = [];
	defer free(mine);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		if (g.nodes[i].file == fi) {
			append(mine, i)!;
			append(remap, 0z)!;
			append(old, g.nodes[i])!;
		} else {
			append(remap, len(kept))!;
			append(kept, g.nodes[i])!;
		};
	};
	free(g.nodes);
	g.nodes = kept;

	const f = &g.files[fi];
	free(f.src);
	free(f.mask);
	free(f.starts);
	f.src = [];
	append(f.src, src...)!;
	f.starts = line_starts(f.src);
	f.mask = build_mask(f.lang, f.src, f.starts);
	const first = len(g.nodes);
	extract(g, fi);
	for (let i = first; i < len(g.nodes); i += 1) {
		for (let j = 0z; j < len(old); j += 1) {
			if (old[j].name == g.nodes[i].name && old[j].kind == g.nodes[i].kind) {
				g.nodes[i].x = old[j].x;
				g.nodes[i].y = old[j].y;
				g.nodes[i].pinned = old[j].pinned;
				g.nodes[i].hidden = old[j].hidden;
				g.nodes[i].off = old[j].off;
				g.nodes[i].w = old[j].w;
				g.nodes[i].h = old[j].h;
				g.nodes[i].placed = true;
				break;
			};
		};
	};
	// New symbols follow the filters; while a focus is on they stay out of the neighbourhood.
	for (let i = first; i < len(g.nodes); i += 1) {
		if (!g.nodes[i].placed) {
			const nd = &g.nodes[i];
			nd.off = (g.hide_tests && nd.test)
				|| (g.kinds == 1 && nd.kind != nkind::FN)
				|| (g.kinds == 2 && nd.kind != nkind::TYPE);
			nd.hidden = nd.off || g.focused;
		};
	};
	// Same names in the same order (the usual edit of a body): only this file is read again.
	let same = len(old) == len(g.nodes) - first;
	for (let j = 0z; same && j < len(old); j += 1) {
		same = old[j].name == g.nodes[first + j].name;
	};
	for (let j = 0z; j < len(old); j += 1) {
		free(old[j].name);
	};
	if (same) {
		for (let j = 0z; j < len(mine); j += 1) {
			remap[mine[j]] = first + j;
		};
		relink(g, remap, first);
	} else {
		link(g);
	};
	place_new(g);
	build_pairs(g);
};

export fn refresh(g: *graph) void = recompute(g);

// ---- links ----

fn fnv(s: str) u32 = {
	let h = 2166136261u32;
	const b = strings::toutf8(s);
	for (let i = 0z; i < len(b); i += 1) {
		h = (h ^ b[i]: u32) * 16777619u32;
	};
	return h;
};

// The name that other code uses: for "M.name" or "A::b" the last part.
fn short_name(n: str) str = {
	const b = strings::toutf8(n);
	let s = len(b);
	for (s > 0 && b[s - 1] != 46 && b[s - 1] != 58) {
		s -= 1;
	};
	return strings::fromutf8_unsafe(b[s..]);
};

// Open-addressing table of node indices by short name (len(nodes) means empty).
fn name_table(g: *graph) []size = {
	const n = len(g.nodes);
	let cap = 16z;
	for (cap < n * 4) {
		cap *= 2;
	};
	let table: []size = alloc([n...], cap)!;
	for (let i = 0z; i < n; i += 1) {
		const nm = short_name(g.nodes[i].name);
		if (len(nm) < 2) {
			continue;
		};
		let h = (fnv(nm): size) & (cap - 1);
		for (table[h] != n) {
			h = (h + 1) & (cap - 1);
		};
		table[h] = i;
	};
	return table;
};

// Adds the edges that start at node i: one to every node whose name its code mentions.
fn scan_node(g: *graph, i: size, table: []size, stamp: []size) void = {
	const n = len(g.nodes);
	const cap = len(table);
	const nd = &g.nodes[i];
	const f = &g.files[nd.file];
	let p = nd.start;
	const end = nd.end;
	for (p < end) {
		if (!is_start(f.src[p]) || (p > 0 && is_ident(f.src[p - 1])) || !is_code(f.mask, p)) {
			p += 1;
			continue;
		};
		let q = p;
		for (q < end && is_ident(f.src[q])) {
			q += 1;
		};
		const tok_start = p;
		p = q;
		if (tok_start < nd.name_at + len(strings::toutf8(nd.name)) && tok_start >= nd.name_at) {
			continue;
		};
		const w = strings::fromutf8_unsafe(f.src[tok_start..q]);
		if (len(w) < 2) {
			continue;
		};
		// a name with more than three definitions says nothing
		let cand: [4]size = [0z...];
		let nc = 0z;
		let h = (fnv(w): size) & (cap - 1);
		for (table[h] != n) {
			const j = table[h];
			if (j != i && short_name(g.nodes[j].name) == w) {
				if (nc < len(cand)) {
					cand[nc] = j;
				};
				nc += 1;
			};
			h = (h + 1) & (cap - 1);
		};
		if (nc == 0 || nc > 3) {
			continue;
		};
		// Prefer definitions in the same file.
		let same = 0z;
		for (let c = 0z; c < nc; c += 1) {
			if (g.nodes[cand[c]].file == nd.file) {
				same += 1;
			};
		};
		for (let c = 0z; c < nc; c += 1) {
			const j = cand[c];
			if (same > 0 && g.nodes[j].file != nd.file) {
				continue;
			};
			if (stamp[j] == i + 1) {
				continue;
			};
			stamp[j] = i + 1;
			append(g.edges, edge { from = i, to = j })!;
		};
	};
};

// Counts the links of every node and lists them per node.
fn index_links(g: *graph) void = {
	const n = len(g.nodes);
	for (let i = 0z; i < n; i += 1) {
		g.nodes[i].deg = 0;
	};
	for (let e = 0z; e < len(g.edges); e += 1) {
		g.nodes[g.edges[e].from].deg += 1;
		g.nodes[g.edges[e].to].deg += 1;
	};
	free(g.adj_at);
	g.adj_at = alloc([0z...], n + 1)!;
	for (let i = 0z; i < n; i += 1) {
		g.adj_at[i + 1] = g.adj_at[i] + g.nodes[i].deg;
	};
	free(g.adj);
	g.adj = [];
	if (len(g.edges) == 0) {
		return;
	};
	g.adj = alloc([0z...], g.adj_at[n])!;
	let put: []size = alloc([0z...], n)!;
	defer free(put);
	for (let e = 0z; e < len(g.edges); e += 1) {
		const a = g.edges[e].from;
		const b = g.edges[e].to;
		g.adj[g.adj_at[a] + put[a]] = e;
		put[a] += 1;
		g.adj[g.adj_at[b] + put[b]] = e;
		put[b] += 1;
	};
};

// The links that touch node i, as indices into edges.
export fn links_of(g: *graph, i: size) []size = {
	if (i + 1 >= len(g.adj_at)) {
		return [];
	};
	return g.adj[g.adj_at[i]..g.adj_at[i + 1]];
};

// Linking a big project takes long, so it can be done a slice at a time.
export type linker = struct {
	table: []size,
	stamp: []size,
	next: size,
};

export fn link_start(g: *graph) linker = {
	delete(g.edges[..]);
	const n = len(g.nodes);
	for (let i = 0z; i < n; i += 1) {
		g.nodes[i].checked = CHECK_GUESS;
	};
	let stamp: []size = [];
	if (n > 0) stamp = alloc([0z...], n)!;
	return linker { table = name_table(g), stamp = stamp, next = 0 };
};

// Reads up to count more symbols. True once the links are complete and the linker is freed.
export fn link_step(g: *graph, l: *linker, count: size) bool = {
	const n = len(g.nodes);
	for (let k = 0z; k < count && l.next < n; k += 1) {
		scan_node(g, l.next, l.table, l.stamp);
		l.next += 1;
	};
	if (l.next < n) return false;
	index_links(g);
	link_drop(l);
	return true;
};

export fn link_drop(l: *linker) void = {
	free(l.table);
	free(l.stamp);
	l.table = [];
	l.stamp = [];
};

// Builds the edges: node A is linked to node B when the code of A mentions the name of B.
export fn link(g: *graph) void = {
	let l = link_start(g);
	for (!link_step(g, &l, 1024)) void;
};

// The innermost symbol of file fi that holds the line.
export fn node_at(g: *graph, fi: size, line: size) (size | void) = {
	let best = len(g.nodes);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const n = &g.nodes[i];
		if (n.file != fi || line < n.line || line > n.end_line) continue;
		if (best == len(g.nodes) || n.end_line - n.line < g.nodes[best].end_line - g.nodes[best].line) {
			best = i;
		};
	};
	if (best < len(g.nodes)) return best;
};

// Replaces the guessed users of target with the ones a language server found.
export fn set_users(g: *graph, target: size, users: []size) void = {
	let w = 0z;
	for (let e = 0z; e < len(g.edges); e += 1) {
		if (g.edges[e].to == target) continue;
		g.edges[w] = g.edges[e];
		w += 1;
	};
	delete(g.edges[w..]);
	for (let i = 0z; i < len(users); i += 1) {
		if (users[i] == target) continue;
		let seen = false;
		for (let j = 0z; j < i; j += 1) {
			if (users[j] == users[i]) seen = true;
		};
		if (!seen) append(g.edges, edge { from = users[i], to = target })!;
	};
	g.nodes[target].checked = CHECK_KNOWN;
	index_links(g);
	build_pairs(g);
};

// Links again after one file changed and kept its names: the nodes from `first` on are read,
// the edges of all other nodes only get their new indices.
fn relink(g: *graph, remap: []size, first: size) void = {
	const n = len(g.nodes);
	let w = 0z;
	for (let e = 0z; e < len(g.edges); e += 1) {
		const from = remap[g.edges[e].from];
		if (from >= first) {
			continue;
		};
		g.edges[w] = edge { from = from, to = remap[g.edges[e].to] };
		w += 1;
	};
	delete(g.edges[w..]);
	// the edited code brings new guesses, so ask about everyone again
	for (let i = 0z; i < n; i += 1) {
		g.nodes[i].checked = CHECK_GUESS;
	};
	if (first < n) {
		const table = name_table(g);
		defer free(table);
		let stamp: []size = alloc([0z...], n)!;
		defer free(stamp);
		for (let i = first; i < n; i += 1) {
			scan_node(g, i, table, stamp);
		};
	};
	index_links(g);
};

// ---- layout ----
// Two levels: cards are packed into shelves inside a file "frame", frames move by a small
// force simulation. Cards never move on their own, so dragging and zooming don't shake anything.

def GOLDEN: f32 = 2.39996323f32;
// Free space between the cards of a frame, and between frames.
export def CARD_GAP: f32 = 34.0f32;
export def FRAME_PAD: f32 = 40.0f32;
export def FRAME_TOP: f32 = 56.0f32;
def FRAME_GAP: f32 = 90.0f32;
// Space around a folder block (it holds the folder's name above the frames).
export def BLOCK_GAP: f32 = 360.0f32;

// Packs the given nodes (indices, in order) into shelves, the top-left corner at (x0, y0).
fn pack(g: *graph, idx: []size, x0: f32, y0: f32) void = {
	let area = 0.0f32;
	let maxw = 0.0f32;
	for (let k = 0z; k < len(idx); k += 1) {
		const n = &g.nodes[idx[k]];
		area += (n.w + CARD_GAP) * (n.h + CARD_GAP);
		if (n.w > maxw) {
			maxw = n.w;
		};
	};
	let rowmax = math::sqrtf64(area: f64): f32 * 1.45f32;
	if (rowmax < maxw + CARD_GAP) {
		rowmax = maxw + CARD_GAP;
	};
	let x = x0;
	let y = y0;
	let rowh = 0.0f32;
	for (let k = 0z; k < len(idx); k += 1) {
		const n = &g.nodes[idx[k]];
		if (x > x0 && x - x0 + n.w > rowmax) {
			x = x0;
			y += rowh + CARD_GAP;
			rowh = 0.0f32;
		};
		n.x = x + n.w / 2.0f32;
		n.y = y + n.h / 2.0f32;
		n.placed = true;
		x += n.w + CARD_GAP;
		if (n.h > rowh) {
			rowh = n.h;
		};
	};
};

type box = struct {
	any: bool,
	x0: f32,
	y0: f32,
	x1: f32,
	y1: f32,
};

// Bounds of the shown cards of every file, in one pass: asking file by file is quadratic.
fn file_boxes(g: *graph) []box = {
	let out: []box = alloc([box {
		any = false, x0 = 1.0e9f32, y0 = 1.0e9f32, x1 = -1.0e9f32, y1 = -1.0e9f32,
	}...], len(g.files))!;
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const n = &g.nodes[i];
		if (n.hidden || !n.placed) {
			continue;
		};
		let b = &out[n.file];
		b.any = true;
		b.x0 = if (n.x - n.w / 2.0f32 < b.x0) n.x - n.w / 2.0f32 else b.x0;
		b.y0 = if (n.y - n.h / 2.0f32 < b.y0) n.y - n.h / 2.0f32 else b.y0;
		b.x1 = if (n.x + n.w / 2.0f32 > b.x1) n.x + n.w / 2.0f32 else b.x1;
		b.y1 = if (n.y + n.h / 2.0f32 > b.y1) n.y + n.h / 2.0f32 else b.y1;
	};
	return out;
};

// Moves every card of a file.
export fn move_file(g: *graph, fi: size, dx: f32, dy: f32) void = {
	g.files[fi].cx += dx;
	g.files[fi].cy += dy;
	for (let i = 0z; i < len(g.nodes); i += 1) {
		if (g.nodes[i].file == fi) {
			g.nodes[i].x += dx;
			g.nodes[i].y += dy;
		};
	};
};

// Gives every card without a position a place: new files get a spot on a spiral and a tidy pack,
// new cards of a known file go below its existing ones.
export fn place_new(g: *graph) void = {
	const nf = len(g.files);
	if (nf == 0) {
		return;
	};
	let fresh: []bool = alloc([false...], nf)!;
	defer free(fresh);
	let n_fresh = 0z;
	let ext_sum = 0.0f32;
	let placed_files = 0z;
	// One pass over the nodes: per file the left edge and the bottom of the placed cards
	// (hidden ones count too) and the cards that still need a place.
	let have: []bool = alloc([false...], nf)!;
	defer free(have);
	let left: []f32 = alloc([0.0f32...], nf)!;
	defer free(left);
	let bottom: []f32 = alloc([0.0f32...], nf)!;
	defer free(bottom);
	let counts: []size = alloc([0z...], nf + 1)!;
	defer free(counts);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const n = &g.nodes[i];
		const f = n.file;
		if (!n.placed) {
			counts[f + 1] += 1;
			continue;
		};
		if (!have[f]) {
			have[f] = true;
			placed_files += 1;
			left[f] = n.x - n.w / 2.0f32;
			bottom[f] = n.y + n.h / 2.0f32;
			continue;
		};
		if (n.x - n.w / 2.0f32 < left[f]) {
			left[f] = n.x - n.w / 2.0f32;
		};
		if (n.y + n.h / 2.0f32 > bottom[f]) {
			bottom[f] = n.y + n.h / 2.0f32;
		};
	};
	for (let f = 0z; f < nf; f += 1) {
		counts[f + 1] += counts[f];
	};
	if (counts[nf] == 0) {
		return;
	};
	let flat: []size = alloc([0z...], counts[nf])!;
	defer free(flat);
	let put: []size = alloc([0z...], nf)!;
	defer free(put);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		if (!g.nodes[i].placed) {
			const f = g.nodes[i].file;
			flat[counts[f] + put[f]] = i;
			put[f] += 1;
		};
	};
	for (let fi = 0z; fi < nf; fi += 1) {
		const idx = flat[counts[fi]..counts[fi + 1]];
		if (len(idx) == 0) {
			continue;
		};
		if (have[fi]) {
			pack(g, idx, left[fi], bottom[fi] + CARD_GAP);
			continue;
		};
		pack(g, idx, 0.0f32, 0.0f32);
		let x0 = 1.0e9f32;
		let y0 = 1.0e9f32;
		let x1 = -1.0e9f32;
		let y1 = -1.0e9f32;
		for (let k = 0z; k < len(idx); k += 1) {
			const n = &g.nodes[idx[k]];
			x0 = if (n.x - n.w / 2.0f32 < x0) n.x - n.w / 2.0f32 else x0;
			y0 = if (n.y - n.h / 2.0f32 < y0) n.y - n.h / 2.0f32 else y0;
			x1 = if (n.x + n.w / 2.0f32 > x1) n.x + n.w / 2.0f32 else x1;
			y1 = if (n.y + n.h / 2.0f32 > y1) n.y + n.h / 2.0f32 else y1;
		};
		// the frame is centred on its spiral spot below, once all sizes are known
		g.files[fi].cx = (x0 + x1) / 2.0f32;
		g.files[fi].cy = (y0 + y1) / 2.0f32;
		fresh[fi] = true;
		n_fresh += 1;
		const w = x1 - x0 + 2.0f32 * FRAME_PAD;
		const h = y1 - y0 + FRAME_TOP + FRAME_PAD;
		ext_sum += if (w > h) w else h;
	};
	if (n_fresh == 0) {
		return;
	};
	// Spiral spacing follows the size of the frames, so a big project doesn't start as one pile
	// that the simulation then needs thousands of steps to pull apart.
	let spacing = 1.15f32 * ext_sum / (n_fresh: f32) + FRAME_GAP;
	if (spacing < 900.0f32) {
		spacing = 900.0f32;
	};
	let dxs: []f32 = alloc([0.0f32...], len(g.files))!;
	defer free(dxs);
	let dys: []f32 = alloc([0.0f32...], len(g.files))!;
	defer free(dys);
	for (let fi = 0z; fi < len(g.files); fi += 1) {
		if (!fresh[fi]) {
			continue;
		};
		const ang = (placed_files: f32) * GOLDEN;
		const r = spacing * math::sqrtf64((placed_files: f64) + 0.5f64): f32;
		dxs[fi] = r * math::cosf64(ang: f64): f32 - g.files[fi].cx;
		dys[fi] = r * math::sinf64(ang: f64): f32 - g.files[fi].cy;
		g.files[fi].cx += dxs[fi];
		g.files[fi].cy += dys[fi];
		placed_files += 1;
	};
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const f = g.nodes[i].file;
		if (fresh[f]) {
			g.nodes[i].x += dxs[f];
			g.nodes[i].y += dys[f];
		};
	};
};

// Restarts the simulation of the frames (gently: pass less than 1 to only resolve overlaps).
export fn reheat(g: *graph) void = {
	g.alpha = 1.0f32;
};

export fn settle(g: *graph) void = {
	if (g.alpha < 0.4f32) {
		g.alpha = 0.4f32;
	};
};

export fn moving(g: *graph) bool = g.alpha > 0.02f32;

export fn hold(g: *graph, fi: size) void = {
	g.holding = true;
	g.held = fi;
};

export fn release(g: *graph) void = {
	g.holding = false;
};

// One simulation step of the frames.
fn step_once(g: *graph, forces: bool) f32 = {
	g.overlap = false;
	const nf = len(g.files);
	if (nf == 0) {
		return 0.0f32;
	};
	let bx0: []f32 = alloc([0.0f32...], nf)!;
	defer free(bx0);
	let by0: []f32 = alloc([0.0f32...], nf)!;
	defer free(by0);
	let bx1: []f32 = alloc([0.0f32...], nf)!;
	defer free(bx1);
	let by1: []f32 = alloc([0.0f32...], nf)!;
	defer free(by1);
	let vis: []bool = alloc([false...], nf)!;
	defer free(vis);
	for (let i = 0z; i < nf; i += 1) {
		bx0[i] = 1.0e9f32;
		by0[i] = 1.0e9f32;
		bx1[i] = -1.0e9f32;
		by1[i] = -1.0e9f32;
	};
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const n = &g.nodes[i];
		if (n.hidden) {
			continue;
		};
		const f = n.file;
		vis[f] = true;
		bx0[f] = if (n.x - n.w / 2.0f32 < bx0[f]) n.x - n.w / 2.0f32 else bx0[f];
		by0[f] = if (n.y - n.h / 2.0f32 < by0[f]) n.y - n.h / 2.0f32 else by0[f];
		bx1[f] = if (n.x + n.w / 2.0f32 > bx1[f]) n.x + n.w / 2.0f32 else bx1[f];
		by1[f] = if (n.y + n.h / 2.0f32 > by1[f]) n.y + n.h / 2.0f32 else by1[f];
	};
	// Frame boxes include the padding and the title strip.
	for (let i = 0z; i < nf; i += 1) {
		if (vis[i]) {
			bx0[i] -= FRAME_PAD;
			bx1[i] += FRAME_PAD;
			by0[i] -= FRAME_TOP;
			by1[i] += FRAME_PAD;
		};
	};

	let fx: []f32 = alloc([0.0f32...], nf)!;
	defer free(fx);
	let fy: []f32 = alloc([0.0f32...], nf)!;
	defer free(fy);
	let cx: []f32 = alloc([0.0f32...], nf)!;
	defer free(cx);
	let cy: []f32 = alloc([0.0f32...], nf)!;
	defer free(cy);

	// Only frames that are close can overlap: sweep them by left edge instead of trying
	// every pair. The order from the last step is nearly right, so insertion sort is cheap.
	if (len(g.order) != nf) {
		delete(g.order[..]);
		for (let i = 0z; i < nf; i += 1) {
			append(g.order, i)!;
		};
	};
	for (let a = 1z; a < nf; a += 1) {
		const k = g.order[a];
		let b = a;
		for (b > 0 && sweep_before(&vis, &bx0, k, g.order[b - 1])) {
			g.order[b] = g.order[b - 1];
			b -= 1;
		};
		g.order[b] = k;
	};
	for (let a = 0z; a < nf; a += 1) {
		const i = g.order[a];
		if (!vis[i]) {
			continue;
		};
		for (let b = a + 1; b < nf; b += 1) {
			const j = g.order[b];
			if (!vis[j]) {
				continue;
			};
			if (bx0[j] >= bx1[i] + FRAME_GAP) {
				break;
			};
			const wi = bx1[i] - bx0[i];
			const hi = by1[i] - by0[i];
			const wj = bx1[j] - bx0[j];
			const hj = by1[j] - by0[j];
			let dx = (bx0[j] + bx1[j]) / 2.0f32 - (bx0[i] + bx1[i]) / 2.0f32;
			let dy = (by0[j] + by1[j]) / 2.0f32 - (by0[i] + by1[i]) / 2.0f32;
			if (dx == 0.0f32 && dy == 0.0f32) {
				dx = 1.0f32 + ((i + j) % 5): f32;
				dy = 0.5f32;
			};
			const adx = if (dx < 0.0f32) -dx else dx;
			const ady = if (dy < 0.0f32) -dy else dy;
			const ox = (wi + wj) / 2.0f32 + FRAME_GAP - adx;
			const oy = (hi + hj) / 2.0f32 + FRAME_GAP - ady;
			if (ox > 0.0f32 && oy > 0.0f32) {
				g.overlap = true;
				// Overlap: separate directly (along the axis of least overlap).
				const si = if (g.holding && g.held == i) 0.0f32 else if (g.holding && g.held == j) 2.0f32 else 1.0f32;
				const sj = if (g.holding && g.held == j) 0.0f32 else if (g.holding && g.held == i) 2.0f32 else 1.0f32;
				if (ox < oy) {
					const s = (if (dx < 0.0f32) -1.0f32 else 1.0f32) * ox * 0.5f32;
					cx[i] -= s * si;
					cx[j] += s * sj;
				} else {
					const s = (if (dy < 0.0f32) -1.0f32 else 1.0f32) * oy * 0.5f32;
					cy[i] -= s * si;
					cy[j] += s * sj;
				};
			};
		};
	};

	if (forces) {
		for (let p = 0z; p < len(g.pairs); p += 1) {
			const i = g.pairs[p].a;
			const j = g.pairs[p].b;
			const w = g.pairs[p].w;
			if (!vis[i] || !vis[j]) {
				continue;
			};
			const wi = bx1[i] - bx0[i];
			const hi = by1[i] - by0[i];
			const wj = bx1[j] - bx0[j];
			const hj = by1[j] - by0[j];
			let dx = (bx0[j] + bx1[j]) / 2.0f32 - (bx0[i] + bx1[i]) / 2.0f32;
			let dy = (by0[j] + by1[j]) / 2.0f32 - (by0[i] + by1[i]) / 2.0f32;
			if (dx == 0.0f32 && dy == 0.0f32) {
				dx = 1.0f32 + ((i + j) % 5): f32;
				dy = 0.5f32;
			};
			const adx = if (dx < 0.0f32) -dx else dx;
			const ady = if (dy < 0.0f32) -dy else dy;
			// Linked files are pulled together until their frames are a little apart.
			const d = math::sqrtf64((dx * dx + dy * dy): f64): f32;
			const gapx = adx - (wi + wj) / 2.0f32;
			const gapy = ady - (hi + hj) / 2.0f32;
			const gap = if (gapx > gapy) gapx else gapy;
			const rest = 2.0f32 * FRAME_GAP;
			if (gap > rest) {
				const k = 0.006f32 * math::sqrtf64(w: f64): f32 * (gap - rest);
				fx[i] += dx / d * k;
				fy[i] += dy / d * k;
				fx[j] -= dx / d * k;
				fy[j] -= dy / d * k;
			};
		};
	};

	// Everything is drawn gently to the middle. The cards move in one pass at the end:
	// moving a file at a time would scan every card once per file.
	let dxs: []f32 = alloc([0.0f32...], nf)!;
	defer free(dxs);
	let dys: []f32 = alloc([0.0f32...], nf)!;
	defer free(dys);
	let moved = 0.0f32;
	let count = 0.0f32;
	for (let i = 0z; i < nf; i += 1) {
		if (!vis[i]) {
			continue;
		};
		if (forces) {
			fx[i] -= (bx0[i] + bx1[i]) / 2.0f32 * 0.002f32;
			fy[i] -= (by0[i] + by1[i]) / 2.0f32 * 0.002f32;
		};
		const held = g.holding && g.held == i;
		let mx = (fx[i] * 0.5f32) * g.alpha + cx[i];
		let my = (fy[i] * 0.5f32) * g.alpha + cy[i];
		if (held) {
			mx = 0.0f32;
			my = 0.0f32;
		};
		const lim = 60.0f32;
		mx = if (mx > lim) lim else if (mx < -lim) -lim else mx;
		my = if (my > lim) lim else if (my < -lim) -lim else my;
		dxs[i] = mx;
		dys[i] = my;
		moved += math::sqrtf64((mx * mx + my * my): f64): f32;
		count += 1.0f32;
	};
	for (let i = 0z; i < nf; i += 1) {
		g.files[i].cx += dxs[i];
		g.files[i].cy += dys[i];
	};
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const f = g.nodes[i].file;
		g.nodes[i].x += dxs[f];
		g.nodes[i].y += dys[f];
	};
	if (count == 0.0f32) {
		return 0.0f32;
	};
	return moved / count;
};

// Runs `steps` simulation steps and cools the layout; returns the average movement.
export fn step(g: *graph, steps: size) f32 = {
	let avg = 0.0f32;
	if (g.by_folders) {
		g.alpha = 0.0f32;
		return 0.0f32;
	};
	for (let i = 0z; i < steps; i += 1) {
		avg = step_once(g, true);
		if (avg < 0.08f32 && !g.overlap) {
			g.alpha *= 0.93f32;
		} else {
			g.alpha *= 0.992f32;
		};
		if (g.alpha < 0.02f32) {
			// Finish: only separate frames that still overlap.
			for (let k = 0z; k < 300 && g.overlap; k += 1) {
				step_once(g, false);
			};
			g.alpha = 0.0f32;
			break;
		};
	};
	return avg;
};

// Like step, but gives up after `ms` milliseconds: with thousands of frames a step is slow
// and the window must keep answering. What is left runs on the next frames.
export fn step_timed(g: *graph, steps: size, ms: i64) f32 = {
	const t0 = time::now(time::clock::MONOTONIC);
	let avg = 0.0f32;
	for (let i = 0z; i < steps && g.alpha > 0.0f32; i += 1) {
		avg = step(g, 1);
		if (time::diff(t0, time::now(time::clock::MONOTONIC)) > ms * 1000000) {
			break;
		};
	};
	return avg;
};

// Bounding box of all shown frames: (min x, min y, max x, max y).
export fn bounds(g: *graph) (f32, f32, f32, f32) = {
	let x0 = 1.0e9f32;
	let y0 = 1.0e9f32;
	let x1 = -1.0e9f32;
	let y1 = -1.0e9f32;
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const n = &g.nodes[i];
		if (n.hidden) {
			continue;
		};
		x0 = if (n.x - n.w / 2.0f32 - FRAME_PAD < x0) n.x - n.w / 2.0f32 - FRAME_PAD else x0;
		y0 = if (n.y - n.h / 2.0f32 - FRAME_TOP < y0) n.y - n.h / 2.0f32 - FRAME_TOP else y0;
		x1 = if (n.x + n.w / 2.0f32 + FRAME_PAD > x1) n.x + n.w / 2.0f32 + FRAME_PAD else x1;
		y1 = if (n.y + n.h / 2.0f32 + FRAME_PAD > y1) n.y + n.h / 2.0f32 + FRAME_PAD else y1;
	};
	if (x0 > x1) {
		return (-200.0f32, -150.0f32, 200.0f32, 150.0f32);
	};
	return (x0, y0, x1, y1);
};

// ---- views: focus, filters, folder layout ----

fn find_key(g: *graph, file: str, name: str) (size | void) = find_node(g, file, name);

// Packs the shown cards of every file again (the frame keeps its center), then arranges the files
// according to the layout mode.
fn relayout(g: *graph) void = {
	// nodes of every file gathered in one pass: a scan per file would be quadratic
	const nfiles = len(g.files);
	if (nfiles == 0) {
		g.alpha = 0.0f32;
		return;
	};
	let counts: []size = alloc([0z...], nfiles + 1)!;
	defer free(counts);
	for (let k = 0z; k < len(g.nodes); k += 1) {
		if (!g.nodes[k].hidden) {
			counts[g.nodes[k].file + 1] += 1;
		};
	};
	for (let f = 0z; f < nfiles; f += 1) {
		counts[f + 1] += counts[f];
	};
	let flat: []size = if (counts[nfiles] == 0) [] else alloc([0z...], counts[nfiles])!;
	defer free(flat);
	let placed: []size = alloc([0z...], nfiles)!;
	defer free(placed);
	for (let k = 0z; k < len(g.nodes); k += 1) {
		if (!g.nodes[k].hidden) {
			const f = g.nodes[k].file;
			flat[counts[f] + placed[f]] = k;
			placed[f] += 1;
		};
	};
	for (let fi = 0z; fi < nfiles; fi += 1) {
		const idx = flat[counts[fi]..counts[fi + 1]];
		if (len(idx) == 0) {
			continue;
		};
		pack(g, idx, 0.0f32, 0.0f32);
		let x0 = 1.0e9f32;
		let y0 = 1.0e9f32;
		let x1 = -1.0e9f32;
		let y1 = -1.0e9f32;
		for (let k = 0z; k < len(idx); k += 1) {
			const n = &g.nodes[idx[k]];
			x0 = if (n.x - n.w / 2.0f32 < x0) n.x - n.w / 2.0f32 else x0;
			y0 = if (n.y - n.h / 2.0f32 < y0) n.y - n.h / 2.0f32 else y0;
			x1 = if (n.x + n.w / 2.0f32 > x1) n.x + n.w / 2.0f32 else x1;
			y1 = if (n.y + n.h / 2.0f32 > y1) n.y + n.h / 2.0f32 else y1;
		};
		const dx = g.files[fi].cx - (x0 + x1) / 2.0f32;
		const dy = g.files[fi].cy - (y0 + y1) / 2.0f32;
		for (let k = 0z; k < len(idx); k += 1) {
			g.nodes[idx[k]].x += dx;
			g.nodes[idx[k]].y += dy;
		};
	};
	if (g.by_folders) {
		layout_folders(g);
		g.alpha = 0.0f32;
	} else {
		g.alpha = 1.0f32;
	};
};

// Order for the sweep: shown frames by left edge, hidden ones last.
fn sweep_before(vis: *[]bool, bx0: *[]f32, k: size, other: size) bool = {
	if (vis[k] != vis[other]) {
		return vis[k];
	};
	return vis[k] && bx0[other] > bx0[k];
};

fn cmp_key(a: const *opaque, b: const *opaque) int = {
	const x = *(a: *u64);
	const y = *(b: *u64);
	return if (x < y) -1 else if (x > y) 1 else 0;
};

// Counts the links between every pair of files that are both shown.
fn build_pairs(g: *graph) void = {
	delete(g.pairs[..]);
	delete(g.flinks[..]);
	g.links = 0;
	const nf = len(g.files): u64;
	let keys: []u64 = [];
	defer free(keys);
	let dirs: []u64 = [];
	defer free(dirs);
	for (let e = 0z; e < len(g.edges); e += 1) {
		const na = &g.nodes[g.edges[e].from];
		const nb = &g.nodes[g.edges[e].to];
		if (na.hidden || nb.hidden) {
			continue;
		};
		g.links += 1;
		if (na.file == nb.file) {
			continue;
		};
		const lo = if (na.file < nb.file) na.file else nb.file;
		const hi = if (na.file < nb.file) nb.file else na.file;
		append(keys, (lo: u64) * nf + (hi: u64))!;
		append(dirs, (na.file: u64) * nf + (nb.file: u64))!;
	};
	if (len(keys) == 0) {
		return;
	};
	sort::sort(dirs, size(u64), &cmp_key)!;
	let d = 0z;
	for (d < len(dirs)) {
		let end = d;
		for (end < len(dirs) && dirs[end] == dirs[d]) {
			end += 1;
		};
		append(g.flinks, filelink {
			from = (dirs[d] / nf): size,
			to = (dirs[d] % nf): size,
			w = (end - d): f32,
		})!;
		d = end;
	};
	sort::sort(keys, size(u64), &cmp_key)!;
	let at = 0z;
	for (at < len(keys)) {
		let end = at;
		for (end < len(keys) && keys[end] == keys[at]) {
			end += 1;
		};
		append(g.pairs, filepair {
			a = (keys[at] / nf): size,
			b = (keys[at] % nf): size,
			w = (end - at): f32,
		})!;
		at = end;
	};
};

// Recomputes which nodes are shown (focus neighbourhood and filters) and lays them out.
fn recompute(g: *graph) void = {
	const n = len(g.nodes);
	if (n == 0) {
		// alloc([x...], 0) aborts in Hare: an empty graph has nothing to compute.
		g.focused = false;
		relayout(g);
		return;
	};
	let level: []size = alloc([0z...], n)!;
	defer free(level);
	const far = 1000000z;
	for (let i = 0z; i < n; i += 1) {
		level[i] = far;
	};
	let fnode = n;
	if (g.has_focus) {
		match (find_key(g, g.focus_file, g.focus_name)) {
		case let i: size =>
			fnode = i;
		case void => void;
		};
	};
	g.focused = fnode < n;
	if (g.focused) {
		level[fnode] = 0;
		let queue: []size = [];
		defer free(queue);
		append(queue, fnode)!;
		for (let q = 0z; q < len(queue); q += 1) {
			const i = queue[q];
			if (level[i] >= g.depth) {
				continue;
			};
			const ls = links_of(g, i);
			for (let k = 0z; k < len(ls); k += 1) {
				const ed = g.edges[ls[k]];
				// dir 0 = both ways, 1 = what the symbol uses, 2 = what uses the symbol.
				if ((ed.from == i && g.dir == 2) || (ed.to == i && g.dir == 1)) {
					continue;
				};
				const j = if (ed.from == i) ed.to else ed.from;
				if (level[j] == far) {
					level[j] = level[i] + 1;
					append(queue, j)!;
				};
			};
		};
	};
	for (let i = 0z; i < n; i += 1) {
		const nd = &g.nodes[i];
		nd.off = (g.hide_tests && nd.test)
			|| (g.kinds == 1 && nd.kind != nkind::FN)
			|| (g.kinds == 2 && nd.kind != nkind::TYPE);
		if (i == fnode) {
			nd.off = false;
		};
		nd.hidden = nd.off || (g.focused && level[i] > g.depth);
	};
	relayout(g);
	build_pairs(g);
};

// Shows only the neighbourhood of one symbol (depth links away; dir as in the graph struct).
export fn set_focus(g: *graph, i: size, depth: size, dir: u8) void = {
	if (len(g.focus_file) > 0) {
		free(g.focus_file);
		free(g.focus_name);
	};
	g.focus_file = strings::dup(g.files[g.nodes[i].file].path)!;
	g.focus_name = strings::dup(g.nodes[i].name)!;
	g.has_focus = true;
	g.depth = depth;
	g.dir = dir;
	recompute(g);
};

export fn clear_focus(g: *graph) void = {
	g.has_focus = false;
	recompute(g);
};

export fn set_filters(g: *graph, hide_tests: bool, kinds: u8) void = {
	g.hide_tests = hide_tests;
	g.kinds = kinds;
	recompute(g);
};

export fn set_by_folders(g: *graph, on: bool) void = {
	g.by_folders = on;
	relayout(g);
};

// Rebuilds the folder groups: files of the same folder form a group (in path order).
fn assign_groups(g: *graph) void = {
	for (let i = 0z; i < len(g.group_names); i += 1) {
		free(g.group_names[i]);
	};
	delete(g.group_names[..]);
	for (let fi = 0z; fi < len(g.files); fi += 1) {
		const d = paths::dirname(g.files[fi].path);
		let found = len(g.group_names);
		for (let k = 0z; k < len(g.group_names); k += 1) {
			if (g.group_names[k] == d) {
				found = k;
				break;
			};
		};
		if (found == len(g.group_names)) {
			append(g.group_names, strings::dup(d)!)!;
		};
		g.files[fi].group = found;
	};
};

// Arranges the file frames: one block per folder (files in rows), the blocks in rows too.
fn layout_folders(g: *graph) void = {
	assign_groups(g);
	const nf = len(g.files);
	const ng = len(g.group_names);
	if (nf == 0 || ng == 0) {
		return;
	};
	// Order of the groups: by folder name.
	let order: []size = [];
	defer free(order);
	for (let k = 0z; k < ng; k += 1) {
		append(order, k)!;
	};
	for (let i = 1z; i < len(order); i += 1) {
		let j = i;
		for (j > 0 && strings::compare(g.group_names[order[j - 1]], g.group_names[order[j]]) > 0) {
			const t = order[j];
			order[j] = order[j - 1];
			order[j - 1] = t;
			j -= 1;
		};
	};
	// Frame sizes.
	let fw: []f32 = alloc([0.0f32...], nf)!;
	defer free(fw);
	let fh: []f32 = alloc([0.0f32...], nf)!;
	defer free(fh);
	let fx: []f32 = alloc([0.0f32...], nf)!;
	defer free(fx);
	let fy: []f32 = alloc([0.0f32...], nf)!;
	defer free(fy);
	let tx: []f32 = alloc([0.0f32...], nf)!;
	defer free(tx);
	let ty: []f32 = alloc([0.0f32...], nf)!;
	defer free(ty);
	let has: []bool = alloc([false...], nf)!;
	defer free(has);
	const boxes = file_boxes(g);
	defer free(boxes);
	for (let fi = 0z; fi < nf; fi += 1) {
		const b = &boxes[fi];
		if (!b.any) {
			continue;
		};
		has[fi] = true;
		fw[fi] = b.x1 - b.x0 + 2.0f32 * FRAME_PAD;
		fh[fi] = b.y1 - b.y0 + FRAME_PAD + FRAME_TOP;
		fx[fi] = b.x0 - FRAME_PAD;
		fy[fi] = b.y0 - FRAME_TOP;
	};
	// Inside a group: rows of frames. bw/bh = block size, tx/ty = frame position inside the block.
	let bw: []f32 = alloc([0.0f32...], ng)!;
	defer free(bw);
	let bh: []f32 = alloc([0.0f32...], ng)!;
	defer free(bh);
	let bx: []f32 = alloc([0.0f32...], ng)!;
	defer free(bx);
	let by: []f32 = alloc([0.0f32...], ng)!;
	defer free(by);
	for (let k = 0z; k < ng; k += 1) {
		let area = 0.0f32;
		let maxw = 0.0f32;
		for (let fi = 0z; fi < nf; fi += 1) {
			if (g.files[fi].group == k && has[fi]) {
				area += (fw[fi] + FRAME_GAP) * (fh[fi] + FRAME_GAP);
				maxw = if (fw[fi] > maxw) fw[fi] else maxw;
			};
		};
		let rowmax = math::sqrtf64((area * g.aspect): f64): f32;
		if (rowmax < maxw) {
			rowmax = maxw;
		};
		let x = 0.0f32;
		let y = 0.0f32;
		let rowh = 0.0f32;
		let used = 0.0f32;
		for (let fi = 0z; fi < nf; fi += 1) {
			if (g.files[fi].group != k || !has[fi]) {
				continue;
			};
			if (x > 0.0f32 && x + fw[fi] > rowmax) {
				x = 0.0f32;
				y += rowh + FRAME_GAP;
				rowh = 0.0f32;
			};
			tx[fi] = x;
			ty[fi] = y;
			x += fw[fi] + FRAME_GAP;
			used = if (x - FRAME_GAP > used) x - FRAME_GAP else used;
			rowh = if (fh[fi] > rowh) fh[fi] else rowh;
		};
		bw[k] = used;
		bh[k] = y + rowh;
	};
	// Blocks in rows.
	let total = 0.0f32;
	let maxbw = 0.0f32;
	for (let k = 0z; k < ng; k += 1) {
		total += (bw[k] + BLOCK_GAP) * (bh[k] + BLOCK_GAP);
		maxbw = if (bw[k] > maxbw) bw[k] else maxbw;
	};
	let rowmax = math::sqrtf64((total * g.aspect): f64): f32;
	if (rowmax < maxbw) {
		rowmax = maxbw;
	};
	let x = 0.0f32;
	let y = 0.0f32;
	let rowh = 0.0f32;
	for (let oi = 0z; oi < ng; oi += 1) {
		const k = order[oi];
		if (bw[k] == 0.0f32) {
			continue;
		};
		if (x > 0.0f32 && x + bw[k] > rowmax) {
			x = 0.0f32;
			y += rowh + BLOCK_GAP;
			rowh = 0.0f32;
		};
		bx[k] = x;
		by[k] = y;
		x += bw[k] + BLOCK_GAP;
		rowh = if (bh[k] > rowh) bh[k] else rowh;
	};
	// Move every file to its place.
	for (let fi = 0z; fi < nf; fi += 1) {
		if (!has[fi]) {
			continue;
		};
		const k = g.files[fi].group;
		move_file(g, fi, bx[k] + tx[fi] - fx[fi], by[k] + ty[fi] - fy[fi]);
	};
};

// Number of nodes that are shown.
export fn shown(g: *graph) size = {
	let c = 0z;
	for (let k = 0z; k < len(g.nodes); k += 1) {
		if (!g.nodes[k].hidden) {
			c += 1;
		};
	};
	return c;
};

// ---- tests ----

fn has_node(g: *graph, name: str, kind: nkind, line: size, end_line: size) bool = {
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const n = &g.nodes[i];
		if (n.name == name && n.kind == kind && n.line == line && n.end_line == end_line) {
			return true;
		};
	};
	return false;
};

fn has_edge(g: *graph, from: str, to: str) bool = {
	for (let i = 0z; i < len(g.edges); i += 1) {
		if (g.nodes[g.edges[i].from].name == from && g.nodes[g.edges[i].to].name == to) {
			return true;
		};
	};
	return false;
};

fn build(path: str, text: str) graph = {
	let g = new();
	add_file(&g, path, strings::toutf8(text));
	link(&g);
	return g;
};

@test fn hare_symbols() void = {
	let g = build("a.ha", "use fmt;\n\n// helper() in a comment is not a use\nexport fn greet(name: str) void = {\n\tfmt::println(helper(name))!;\n\tconst s = \"greet(helper)\";\n};\n\nfn helper(s: str) str = s;\n\ntype point = struct {\n\tx: int,\n};\n\n@test fn t() void = {\n\tgreet(\"x\");\n};\n");
	defer finish(&g);
	assert(has_node(&g, "greet", nkind::FN, 3, 6));
	assert(has_node(&g, "helper", nkind::FN, 8, 8));
	assert(has_node(&g, "point", nkind::TYPE, 10, 12));
	assert(has_node(&g, "t", nkind::FN, 14, 16));
	assert(len(g.nodes) == 4);
	assert(has_edge(&g, "greet", "helper"));
	assert(has_edge(&g, "t", "greet"));
	assert(!has_edge(&g, "helper", "greet"));
	assert(len(g.edges) == 2);
};

@test fn rust_symbols() void = {
	let g = build("a.rs", "pub struct Pt {\n    x: i32,\n}\n\nimpl Pt {\n    pub fn new() -> Pt {\n        Pt { x: helper() }\n    }\n}\n\nfn helper() -> i32 { 1 }\n\nenum E { A, B }\n\nfn gen<T: Clone>(t: T) -> T where T: Copy {\n    t\n}\n");
	defer finish(&g);
	assert(has_node(&g, "Pt", nkind::TYPE, 0, 2));
	assert(has_node(&g, "new", nkind::FN, 5, 7));
	assert(has_node(&g, "helper", nkind::FN, 10, 10));
	assert(has_node(&g, "E", nkind::TYPE, 12, 12));
	assert(has_node(&g, "gen", nkind::FN, 14, 16));
	assert(has_edge(&g, "new", "helper"));
	assert(has_edge(&g, "new", "Pt"));
};

@test fn python_symbols() void = {
	let g = build("a.py", "class A:\n    def run(self):\n        # helper()\n        return helper(1)\n\n    def stop(self):\n        pass\n\ndef helper(x):\n    return x\n\nA().run()\n");
	defer finish(&g);
	assert(has_node(&g, "A", nkind::TYPE, 0, 6));
	assert(has_node(&g, "run", nkind::FN, 1, 3));
	assert(has_node(&g, "stop", nkind::FN, 5, 6));
	assert(has_node(&g, "helper", nkind::FN, 8, 9));
	assert(has_edge(&g, "run", "helper"));
	assert(!has_edge(&g, "stop", "helper"));
};

@test fn go_symbols() void = {
	let g = build("a.go", "package main\n\ntype S struct {\n\tn int\n}\n\nfunc (s *S) Get() int {\n\treturn helper(s.n)\n}\n\nfunc helper(n int) int { return n }\n");
	defer finish(&g);
	assert(has_node(&g, "S", nkind::TYPE, 2, 4));
	assert(has_node(&g, "Get", nkind::FN, 6, 8));
	assert(has_node(&g, "helper", nkind::FN, 10, 10));
	assert(has_edge(&g, "Get", "helper"));
};

@test fn js_symbols() void = {
	let g = build("a.js", "function first() {\n  return second(1);\n}\n\nconst second = (x) => {\n  return x;\n};\n\nconst third = y => y + 1;\nclass K {\n  m() { return first(); }\n}\nconst notfn = 5;\n");
	defer finish(&g);
	assert(has_node(&g, "first", nkind::FN, 0, 2));
	assert(has_node(&g, "second", nkind::FN, 4, 6));
	assert(has_node(&g, "third", nkind::FN, 8, 8));
	assert(has_node(&g, "K", nkind::TYPE, 9, 11));
	assert(len(g.nodes) == 4);
	assert(has_edge(&g, "first", "second"));
};

@test fn c_symbols() void = {
	let g = build("a.c", "#include <stdio.h>\n\nstruct node {\n    int v;\n};\n\nstruct node *head;\n\nstatic int helper(int x)\n{\n    return x;\n}\n\nint main(int argc, char **argv) {\n    if (argc) { return helper(1); }\n    printf(\"x\");\n    return 0;\n}\n");
	defer finish(&g);
	assert(has_node(&g, "node", nkind::TYPE, 2, 4));
	assert(has_node(&g, "helper", nkind::FN, 8, 11));
	assert(has_node(&g, "main", nkind::FN, 13, 17));
	assert(len(g.nodes) == 3);
	assert(has_edge(&g, "main", "helper"));
};

@test fn layout_settles_without_overlap() void = {
	let g = new();
	let src: []u8 = [];
	defer free(src);
	append(src, strings::toutf8("fn a() void = { b(); c(); };\nfn b() void = { d(); };\nfn c() void = { d(); e(); };\nfn d() void = { };\nfn e() void = { a(); };\nfn f() void = { };\nfn g2() void = { f(); };\n")...)!;
	add_file(&g, "x.ha", src);
	add_file(&g, "y.ha", src);
	defer finish(&g);
	link(&g);
	place_new(&g);
	step(&g, 2000);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const a = &g.nodes[i];
		assert(a.x == a.x && a.y == a.y);
		for (let j = i + 1; j < len(g.nodes); j += 1) {
			const b = &g.nodes[j];
			const dx = if (a.x > b.x) a.x - b.x else b.x - a.x;
			const dy = if (a.y > b.y) a.y - b.y else b.y - a.y;
			assert(dx >= (a.w + b.w) / 2.0f32 - 1.0f32 || dy >= (a.h + b.h) / 2.0f32 - 1.0f32);
		};
	};
	assert(!moving(&g));
};

@test fn reindex_keeps_positions() void = {
	let g = build("a.ha", "fn alpha() void = { beta(); };\nfn beta() void = { };\n");
	defer finish(&g);
	place_new(&g);
	step(&g, 200);
	const ai = match (find_node(&g, "a.ha", "alpha")) {
	case let i: size =>
		yield i;
	case void =>
		abort("no alpha");
	};
	const ax = g.nodes[ai].x;
	reindex_file(&g, 0, strings::toutf8("fn alpha() void = {\n\tbeta();\n\tgamma();\n};\nfn beta() void = { };\nfn gamma() void = { };\n"));
	assert(len(g.nodes) == 3);
	const ai2 = match (find_node(&g, "a.ha", "alpha")) {
	case let i: size =>
		yield i;
	case void =>
		abort("no alpha");
	};
	assert(g.nodes[ai2].x == ax);
	assert(g.nodes[ai2].end_line == 3);
	assert(has_edge(&g, "alpha", "gamma"));
};

@test fn focus_depth_and_direction() void = {
	let g = build("a.rs", "fn alpha() { beta(); }\nfn beta() { delta(); }\nfn delta() {}\nfn gamma() {}\n");
	defer finish(&g);
	place_new(&g);
	const ib = find_node(&g, "a.rs", "beta") as size;
	set_focus(&g, ib, 1, 0);
	assert(shown(&g) == 3);
	set_focus(&g, ib, 1, 1);
	assert(shown(&g) == 2);
	set_focus(&g, ib, 1, 2);
	assert(shown(&g) == 2);
	const ia = find_node(&g, "a.rs", "alpha") as size;
	set_focus(&g, ia, 2, 1);
	assert(shown(&g) == 3);
	clear_focus(&g);
	assert(shown(&g) == 4);
};

@test fn test_detection_and_filters() void = {
	let g = build("a.ha", "fn work() void = {\n\thelper();\n};\n\nfn helper() void = void;\n\ntype point = struct {\n\tx: int,\n};\n\n@test fn works() void = {\n\twork();\n};\n");
	defer finish(&g);
	place_new(&g);
	assert(len(g.nodes) == 4);
	let tests = 0z;
	for (let i = 0z; i < len(g.nodes); i += 1) {
		if (g.nodes[i].test) {
			tests += 1;
			assert(g.nodes[i].name == "works");
		};
	};
	assert(tests == 1);
	set_filters(&g, true, 0);
	assert(shown(&g) == 3);
	set_filters(&g, false, 2);
	assert(shown(&g) == 1);
	set_filters(&g, true, 1);
	assert(shown(&g) == 2);
	set_filters(&g, false, 0);
	assert(shown(&g) == 4);
};

@test fn rust_test_attribute() void = {
	let g = build("lib.rs", "fn real() {}\n\n#[test]\nfn it_works() {\n\treal();\n}\n");
	defer finish(&g);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		assert(g.nodes[i].test == (g.nodes[i].name == "it_works"));
	};
};

@test fn folders_do_not_overlap() void = {
	let g = new();
	defer finish(&g);
	for (let k = 0z; k < 6; k += 1) {
		const dir = if (k < 3) "src" else "lib";
		const nm = [ "a", "b", "c", "d", "e", "f" ];
		const path = strings::concat("/p/", dir, "/", nm[k], ".rs")!;
		defer free(path);
		add_file(&g, path, strings::toutf8("fn one() {}\nfn two() {}\nfn three() {}\n"));
	};
	link(&g);
	place_new(&g);
	set_by_folders(&g, true);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		for (let j = i + 1; j < len(g.nodes); j += 1) {
			const a = &g.nodes[i];
			const b = &g.nodes[j];
			const ox = (a.w + b.w) / 2.0f32 - (if (a.x > b.x) a.x - b.x else b.x - a.x);
			const oy = (a.h + b.h) / 2.0f32 - (if (a.y > b.y) a.y - b.y else b.y - a.y);
			assert(!(ox > 0.0f32 && oy > 0.0f32));
		};
	};
	assert(len(g.group_names) == 2);
};

@test fn links_per_node() void = {
	let g = build("a.ha", "fn one() void = two();\n\nfn two() void = three();\n\nfn three() void = void;\n");
	defer finish(&g);
	assert(len(g.edges) == 2);
	for (let i = 0z; i < len(g.nodes); i += 1) {
		const ls = links_of(&g, i);
		assert(len(ls) == g.nodes[i].deg);
		for (let k = 0z; k < len(ls); k += 1) {
			assert(g.edges[ls[k]].from == i || g.edges[ls[k]].to == i);
		};
		assert(len(ls) == (if (g.nodes[i].name == "two") 2z else 1z));
	};
};

@test fn reindex_keeps_other_links() void = {
	let g = new();
	defer finish(&g);
	add_file(&g, "a.ha", strings::toutf8("fn first() void = second();\n\nfn second() void = void;\n"));
	add_file(&g, "b.ha", strings::toutf8("fn third() void = first();\n"));
	link(&g);
	place_new(&g);
	refresh(&g);
	assert(len(g.edges) == 2);
	// same names: only the body of second changes
	reindex_file(&g, 0, strings::toutf8("fn first() void = void;\n\nfn second() void = first();\n"));
	assert(len(g.edges) == 2);
	assert(has_edge(&g, "second", "first"));
	assert(has_edge(&g, "third", "first"));
	assert(!has_edge(&g, "first", "second"));
	assert(g.links == 2 && len(g.flinks) == 1);
	assert(g.files[g.flinks[0].from].path == "b.ha" && g.files[g.flinks[0].to].path == "a.ha");
	// a new name: everything is linked again
	reindex_file(&g, 1, strings::toutf8("fn third() void = fourth();\n\nfn fourth() void = second();\n"));
	assert(len(g.edges) == 3);
	assert(has_edge(&g, "third", "fourth"));
	assert(has_edge(&g, "fourth", "second"));
	for (let i = 0z; i < len(g.nodes); i += 1) {
		assert(len(links_of(&g, i)) == g.nodes[i].deg);
	};
};

@test fn empty_graph() void = {
	let g = new();
	defer finish(&g);
	link(&g);
	place_new(&g);
	refresh(&g);
	assert(shown(&g) == 0 && len(links_of(&g, 0)) == 0);
};

@test fn users_from_server() void = {
	let g = new();
	defer finish(&g);
	add_file(&g, "a.rs", strings::toutf8("fn new() {}\nfn a() {\n    new();\n}\n"));
	add_file(&g, "b.rs", strings::toutf8("fn b() {\n    Vec::new();\n}\n"));
	link(&g);
	// by name both callers look like users
	assert(node_at(&g, 0, 2) as size == 1);
	assert(len(g.edges) == 2);
	const only: [_]size = [1, 1, 0];
	set_users(&g, 0, only);
	assert(len(g.edges) == 1 && g.edges[0].from == 1);
	assert(g.nodes[0].checked == CHECK_KNOWN);
	link(&g);
	assert(g.nodes[0].checked == CHECK_GUESS);
};
