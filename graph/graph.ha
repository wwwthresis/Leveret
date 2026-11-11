// graph: a code map.

use bytes;
use math;
use strings;
use syntax;

// Limits that keep huge projects from freezing the editor.
export def MAX_NODES: size = 700;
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
	// Not part of the current view (focus mode): skipped by the layout.
	hidden: bool,
	// Number of edges that touch the node.
	deg: size,
};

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
};

export type graph = struct {
	nodes: []node,
	edges: []edge,
	files: []source,
	// Layout energy: set to 1 by any change, decays to 0 when the layout settles.
	alpha: f32,
};

export fn new() graph = graph {
	nodes = [],
	edges = [],
	files = [],
	alpha = 1.0f32,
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
	for (let i = 0z; i < len(g.files); i += 1) {
		free_source(&g.files[i]);
	};
	free(g.files);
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
