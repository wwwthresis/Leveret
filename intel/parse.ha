use strings;

// Declaration kinds; the numbers double as LSP completion kinds where one exists.
export def FN: u8 = 3;
export def TYPE: u8 = 22;
export def CONST: u8 = 21;
export def VAR: u8 = 6;
export def ENUMVAL: u8 = 20;
export def MODULE: u8 = 9;
export def KEYWORD: u8 = 14;

export type member = struct { name: str, at: size };

// Names borrow from the file's source.
export type decl = struct {
	name: str,
	kind: u8,
	exported: bool,
	start: size,
	name_at: size,
	// end of the signature: before the `=` of a fn, def or let; after a whole type
	sig_end: size,
	members: []member,
};

export type import_ = struct {
	alias: str,
	path: []str,
	names: []str,
	wild: bool,
};

export type file = struct {
	path: str,
	src: []u8,
	// comments and literals blanked out, same offsets as src
	mask: []u8,
	decls: []decl,
	uses: []import_,
};

export fn is_start(c: u8) bool = ((c | 32) >= 97 && (c | 32) <= 122) || c == 95 || c >= 128;
export fn is_ident(c: u8) bool = is_start(c) || (c >= 48 && c <= 57);

fn is_space(c: u8) bool = c == ' ' || c == '\t' || c == '\n' || c == '\r';

export fn skip_ws(m: []u8, p: size) size = {
	let i = p;
	for (i < len(m) && is_space(m[i])) i += 1;
	return i;
};

export fn word_end(m: []u8, p: size) size = {
	let i = p;
	for (i < len(m) && is_ident(m[i])) i += 1;
	return i;
};

fn mask_of(src: []u8) []u8 = {
	let m: []u8 = [];
	append(m, src...)!;
	let i = 0z;
	for (i < len(m)) {
		const c = m[i];
		if (c == '/' && i + 1 < len(m) && m[i + 1] == '/') {
			for (i < len(m) && m[i] != '\n') {
				m[i] = ' ';
				i += 1;
			};
			continue;
		};
		if (c == '"' || c == '\'' || c == '`') {
			const q = c;
			m[i] = ' ';
			i += 1;
			for (i < len(m)) {
				const d = m[i];
				if (d == q) {
					m[i] = ' ';
					i += 1;
					break;
				};
				if (d == '\\' && q != '`' && i + 1 < len(m)) {
					m[i] = ' ';
					if (m[i + 1] != '\n') m[i + 1] = ' ';
					i += 2;
					continue;
				};
				if (d != '\n') m[i] = ' ';
				i += 1;
			};
			continue;
		};
		i += 1;
	};
	return m;
};

fn text(src: []u8, a: size, b: size) str = strings::fromutf8_unsafe(src[a..b]);

// Takes ownership of src.
export fn parse(path: str, src: []u8) file = {
	let f = file {
		path = strings::dup(path)!,
		src = src,
		mask = mask_of(src),
		decls = [],
		uses = [],
	};
	const m = f.mask;
	let i = 0z;
	let depth = 0z;
	let stmt = true;
	let exported = false;
	let exp_at = 0z;
	let skip = false;
	for (i < len(m)) {
		const c = m[i];
		if (c == '(' || c == '[' || c == '{') {
			depth += 1;
			i += 1;
			continue;
		};
		if (c == ')' || c == ']' || c == '}') {
			if (depth > 0) depth -= 1;
			i += 1;
			continue;
		};
		if (c == ';' && depth == 0) {
			stmt = true;
			exported = false;
			skip = false;
			i += 1;
			continue;
		};
		if (depth != 0 || !stmt) {
			i += 1;
			continue;
		};
		if (c == '@') {
			const e = word_end(m, i + 1);
			if (text(src, i + 1, e) == "test") skip = true;
			i = e;
			continue;
		};
		if (!is_start(c)) {
			i += 1;
			continue;
		};
		const e = word_end(m, i);
		const w = text(src, i, e);
		switch (w) {
		case "export" =>
			exported = true;
			exp_at = i;
			i = e;
		case "use" =>
			i = parse_use(&f, e);
		case "fn", "type", "def", "let", "const" =>
			const kind = switch (w) {
			case "fn" => yield FN;
			case "type" => yield TYPE;
			case "def" => yield CONST;
			case => yield VAR;
			};
			i = parse_decl(&f, kind, if (exported) exp_at else i, e, exported, skip);
			stmt = false;
		case =>
			stmt = false;
			i = e;
		};
	};
	return f;
};

export fn finish(f: *file) void = {
	free(f.path);
	free(f.src);
	free(f.mask);
	for (let d .. f.decls) free(d.members);
	free(f.decls);
	for (let u .. f.uses) {
		free(u.path);
		free(u.names);
	};
	free(f.uses);
};

// Header of one declaration, and any `, name = ...` that follows it. Returns the offset of the
// terminating `;` (or the end of the file).
fn parse_decl(f: *file, kind: u8, start: size, after_kw: size, exported: bool, skip: bool) size = {
	const m = f.mask;
	let p = skip_ws(m, after_kw);
	for (true) {
		if (p >= len(m) || !is_start(m[p])) return p;
		const name_end = word_end(m, p);
		let d = decl {
			name = text(f.src, p, name_end),
			kind = kind,
			exported = exported,
			start = start,
			name_at = p,
			sig_end = name_end,
			members = [],
		};
		let q = name_end;
		let pd = 0z;
		let eq: (size | void) = void;
		for (q < len(m)) {
			const c = m[q];
			if (c == '(' || c == '[' || c == '{') {
				pd += 1;
			} else if (c == ')' || c == ']' || c == '}') {
				if (pd > 0) pd -= 1;
			} else if (pd == 0 && c == '=' && eq is void && !(q + 1 < len(m) && m[q + 1] == '=')) {
				eq = q;
				if (kind == FN || kind == CONST || kind == VAR) d.sig_end = q;
				if (kind == TYPE) {
					const w = skip_ws(m, q + 1);
					if (text(f.src, w, word_end(m, w)) == "enum") {
						let b = w;
						for (b < len(m) && m[b] != '{' && m[b] != ';') b += 1;
						if (b < len(m) && m[b] == '{') d.members = enum_members(f, b);
					};
				};
			} else if (pd == 0 && (c == ';' || c == ',')) {
				break;
			};
			q += 1;
		};
		if (eq is void) d.sig_end = q;
		if (kind == TYPE) d.sig_end = q;
		if (!skip) append(f.decls, d)!;
		if (q < len(m) && m[q] == ',' && kind != FN) {
			p = skip_ws(m, q + 1);
			continue;
		};
		return q;
	};
};

fn enum_members(f: *file, open: size) []member = {
	const m = f.mask;
	let out: []member = [];
	let depth = 0z;
	let want = true;
	let i = open;
	for (i < len(m)) {
		const c = m[i];
		if (c == '{' || c == '(' || c == '[') {
			depth += 1;
		} else if (c == '}' || c == ')' || c == ']') {
			depth -= 1;
			if (depth == 0) break;
		} else if (depth == 1 && c == ',') {
			want = true;
		} else if (depth == 1 && want && is_start(c)) {
			const e = word_end(m, i);
			append(out, member { name = text(f.src, i, e), at = i })!;
			want = false;
			i = e;
			continue;
		};
		i += 1;
	};
	return out;
};

// `use a::b;`, `use x = a::b;`, `use a::b::{c, d};`, `use a::b::*;`
fn parse_use(f: *file, after_kw: size) size = {
	const m = f.mask;
	let u = import_ { alias = "", path = [], names = [], wild = false };
	let p = skip_ws(m, after_kw);
	let explicit = "";
	for (true) {
		p = skip_ws(m, p);
		if (p >= len(m)) break;
		const c = m[p];
		if (c == ';') break;
		if (c == '=' && len(u.path) == 1) {
			explicit = u.path[0];
			delete(u.path[0]);
			p += 1;
		} else if (c == '{') {
			p += 1;
			for (p < len(m) && m[p] != '}' && m[p] != ';') {
				if (is_start(m[p])) {
					const e = word_end(m, p);
					append(u.names, text(f.src, p, e))!;
					p = e;
				} else {
					p += 1;
				};
			};
		} else if (c == '*') {
			u.wild = true;
			p += 1;
		} else if (is_start(c)) {
			const e = word_end(m, p);
			append(u.path, text(f.src, p, e))!;
			p = e;
		} else {
			p += 1;
		};
	};
	if (len(u.path) == 0) {
		free(u.path);
		free(u.names);
		return p;
	};
	u.alias = if (len(explicit) > 0) explicit else u.path[len(u.path) - 1];
	append(f.uses, u)!;
	return p;
};
