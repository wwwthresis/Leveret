use fmt;
use fs;
use io;
use os;
use strings;

// Where modules are looked for: the project first, then HAREPATH.
export type ctx = struct {
	roots: []str,
};

export fn new(root: str) ctx = {
	let c = ctx { roots = [] };
	if (len(root) > 0) append(c.roots, strings::dup(root)!)!;
	match (os::getenv("HAREPATH")) {
	case let p: str =>
		let it = strings::tokenize(p, ":");
		for (true) {
			match (strings::next_token(&it)) {
			case let t: str =>
				if (len(t) > 0) append(c.roots, strings::dup(t)!)!;
			case done => break;
			};
		};
	case void =>
		for (let d .. [
			"/usr/local/src/hare/stdlib", "/usr/local/src/hare/third-party",
			"/usr/src/hare/stdlib", "/usr/src/hare/third-party",
		]) {
			append(c.roots, strings::dup(d)!)!;
		};
	};
	return c;
};

export fn ctx_finish(c: *ctx) void = {
	for (let r .. c.roots) free(r);
	free(c.roots);
};

// What a lookup found. Strings are owned by the caller.
export type hit = struct {
	path: str,
	at: size,
	text: str,
};

export type item = struct {
	label: str,
	detail: str,
	kind: u8,
};

export fn hit_finish(h: hit) void = {
	free(h.path);
	free(h.text);
};

export fn items_finish(v: []item) void = {
	for (let i .. v) {
		free(i.label);
		free(i.detail);
	};
	free(v);
};

// ---- files and modules ----

fn read_file(path: str) ([]u8 | void) = {
	const f = match (os::open(path)) {
	case let f: io::file => yield f;
	case => return;
	};
	defer io::close(f)!;
	match (io::drain(f)) {
	case let d: []u8 => return d;
	case => return;
	};
};

fn is_dir(path: str) bool = match (os::stat(path)) {
case let st: fs::filestat => yield fs::isdir(st.mode);
case => yield false;
};

fn dirname(path: str) str = match (strings::rindex(path, '/')) {
case let i: size =>
	yield if (i == 0) "/" else strings::fromutf8_unsafe(strings::toutf8(path)[..i]);
case => yield ".";
};

// Files carrying a tag for another platform don't belong to this build.
fn wrong_platform(name: str) bool = {
	const plus = match (strings::index(name, '+')) {
	case let i: size => yield i;
	case => return false;
	};
	const tag = strings::fromutf8_unsafe(strings::toutf8(name)[plus + 1..]);
	for (let bad .. ["freebsd", "openbsd", "netbsd", "aarch64", "riscv64", "test", "darwin", "windows"]) {
		if (strings::hasprefix(tag, bad)) return true;
	};
	return false;
};

// Sorted .ha files of a directory; the caller frees the strings.
fn ha_files(dir: str) []str = {
	let out: []str = [];
	const it = match (os::iter(dir)) {
	case let i: *fs::iterator => yield i;
	case => return out;
	};
	defer fs::finish(it);
	for (true) {
		const d = match (fs::next(it)) {
		case let d: fs::dirent => yield d;
		case => break;
		};
		if (!strings::hasprefix(d.name, ".") && strings::hassuffix(d.name, ".ha") && !wrong_platform(d.name)) {
			append(out, fmt::asprintf("{}/{}", dir, d.name)!)!;
		};
	};
	for (let i = 1z; i < len(out); i += 1) {
		let j = i;
		for (j > 0 && strings::compare(out[j - 1], out[j]) > 0) {
			const t = out[j - 1];
			out[j - 1] = out[j];
			out[j] = t;
			j -= 1;
		};
	};
	return out;
};

fn free_all(v: []str) void = {
	for (let s .. v) free(s);
	free(v);
};

fn module_dir(c: *ctx, comps: []str) (str | void) = {
	const rel = strings::join("/", comps...)!;
	defer free(rel);
	for (let r .. c.roots) {
		const d = fmt::asprintf("{}/{}", r, rel)!;
		if (is_dir(d)) return d;
		free(d);
	};
	return;
};

fn load(path: str) (file | void) = {
	match (read_file(path)) {
	case let b: []u8 => return parse(path, b);
	case => return;
	};
};

// All parsed files of the package the file belongs to, the file itself (from the editor) first.
fn package_of(path: str, src: []u8) []file = {
	let out: []file = [];
	let own: []u8 = [];
	append(own, src...)!;
	append(out, parse(path, own))!;
	const names = ha_files(dirname(path));
	defer free_all(names);
	for (let n .. names) {
		if (n == path) continue;
		match (load(n)) {
		case let f: file => append(out, f)!;
		case => void;
		};
	};
	return out;
};

fn module_of(c: *ctx, u: *import_) []file = {
	let out: []file = [];
	const dir = match (module_dir(c, u.path)) {
	case let d: str => yield d;
	case => return out;
	};
	defer free(dir);
	const names = ha_files(dir);
	defer free_all(names);
	for (let n .. names) {
		match (load(n)) {
		case let f: file => append(out, f)!;
		case => void;
		};
	};
	return out;
};

fn finish_all(v: []file) void = {
	for (let i = 0z; i < len(v); i += 1) finish(&v[i]);
	free(v);
};

fn find_import(f: *file, alias: str) (*import_ | void) = {
	for (let i = 0z; i < len(f.uses); i += 1) {
		if (f.uses[i].alias == alias) return &f.uses[i];
	};
	return;
};

fn find_decl(files: []file, name: str, exported_only: bool) ((size, size) | void) = {
	for (let fi = 0z; fi < len(files); fi += 1) {
		for (let di = 0z; di < len(files[fi].decls); di += 1) {
			const d = &files[fi].decls[di];
			if (d.name == name && (!exported_only || d.exported)) return (fi, di);
		};
	};
	return;
};

// ---- text helpers ----

fn collapse(s: str) str = {
	let out: []u8 = [];
	let gap = false;
	for (let b .. strings::toutf8(s)) {
		if (b == ' ' || b == '\t' || b == '\n' || b == '\r') {
			gap = len(out) > 0;
			continue;
		};
		if (gap) append(out, ' ')!;
		gap = false;
		append(out, b)!;
	};
	return strings::fromutf8(out)!;
};

// Tabs become spaces so the popup lines up.
fn untab(s: str) str = {
	let out: []u8 = [];
	for (let b .. strings::toutf8(s)) {
		if (b == '\t') {
			append(out, strings::toutf8("    ")...)!;
		} else if (b != '\r') {
			append(out, b)!;
		};
	};
	return strings::fromutf8(out)!;
};

fn trim_end(s: []u8) []u8 = {
	let n = len(s);
	for (n > 0 && (s[n - 1] == ' ' || s[n - 1] == '\t' || s[n - 1] == '\n' || s[n - 1] == '\r')) n -= 1;
	return s[..n];
};

// The `//` lines right above a declaration.
fn doc_above(f: *file, start: size) str = {
	let lines: [](size, size) = [];
	defer free(lines);
	let ls = start;
	for (ls > 0 && f.src[ls - 1] != '\n') ls -= 1;
	for (ls > 0) {
		let pe = ls - 1;
		let ps = pe;
		for (ps > 0 && f.src[ps - 1] != '\n') ps -= 1;
		let q = ps;
		for (q < pe && (f.src[q] == ' ' || f.src[q] == '\t')) q += 1;
		if (!(q + 1 < pe + 1 && q + 1 <= pe && f.src[q] == '/' && q + 1 < len(f.src) && f.src[q + 1] == '/')) break;
		q += 2;
		if (q < pe && f.src[q] == ' ') q += 1;
		insert(lines[0], (q, pe))!;
		ls = ps;
	};
	let out: []u8 = [];
	for (let i = 0z; i < len(lines); i += 1) {
		if (i > 0) append(out, '\n')!;
		append(out, trim_end(f.src[lines[i].0..lines[i].1])...)!;
	};
	return strings::fromutf8(out)!;
};

// Signature plus the comment above it, ready for a popup.
fn describe(f: *file, d: *decl) str = {
	let end = d.sig_end;
	let sig = trim_end(f.src[d.start..end]);
	let text = if (d.kind == TYPE) untab(strings::fromutf8_unsafe(sig)) else collapse(strings::fromutf8_unsafe(sig));
	defer free(text);
	// long types are cut after a dozen lines
	let cut = text;
	let nl = 0z;
	const bytes = strings::toutf8(text);
	for (let i = 0z; i < len(bytes); i += 1) {
		if (bytes[i] == '\n') {
			nl += 1;
			if (nl == 12) {
				cut = strings::fromutf8_unsafe(bytes[..i]);
				break;
			};
		};
	};
	const doc = doc_above(f, d.start);
	defer free(doc);
	if (len(doc) == 0) return strings::dup(cut)!;
	return fmt::asprintf("{}\n\n{}", cut, doc)!;
};

fn short_detail(f: *file, d: *decl) str = {
	const from = switch (d.kind) {
	case FN, CONST, VAR => yield d.name_at + len(d.name);
	case => yield if (d.sig_end > d.name_at + len(d.name)) d.name_at + len(d.name) else d.sig_end;
	};
	let raw = strings::fromutf8_unsafe(trim_end(f.src[from..d.sig_end]));
	let t = collapse(raw);
	if (strings::hasprefix(t, "= ")) {
		const u = strings::dup(strings::fromutf8_unsafe(strings::toutf8(t)[2..]))!;
		free(t);
		t = u;
	};
	if (len(strings::toutf8(t)) > 60) {
		const u = strings::dup(strings::fromutf8_unsafe(strings::toutf8(t)[..60]))!;
		free(t);
		return u;
	};
	return t;
};

fn decl_hit(f: *file, d: *decl) hit = hit {
	path = strings::dup(f.path)!,
	at = d.name_at,
	text = describe(f, d),
};

// ---- the word under the cursor ----

type comp = struct { a: size, b: size };

// `a::b::c` around pos: its parts, and which one pos is in.
fn chain_at(m: []u8, pos: size) (([]comp, size) | void) = {
	let a = if (pos > len(m)) len(m) else pos;
	let b = a;
	for (a > 0 && is_ident(m[a - 1])) a -= 1;
	for (b < len(m) && is_ident(m[b])) b += 1;
	if (a == b || !is_start(m[a])) return;
	let parts: []comp = [];
	append(parts, comp { a = a, b = b })!;
	let k = 0z;
	let s = a;
	for (s >= 3 && m[s - 1] == ':' && m[s - 2] == ':' && is_ident(m[s - 3])) {
		let e = s - 2;
		let x = e;
		for (x > 0 && is_ident(m[x - 1])) x -= 1;
		insert(parts[0], comp { a = x, b = e })!;
		k += 1;
		s = x;
	};
	let t = b;
	for (t + 2 < len(m) && m[t] == ':' && m[t + 1] == ':' && is_start(m[t + 2])) {
		const e = word_end(m, t + 2);
		append(parts, comp { a = t + 2, b = e })!;
		t = e;
	};
	return (parts, k);
};

fn is_keyword(w: str) bool = {
	for (let k .. KEYWORDS) if (k == w) return true;
	return false;
};

def KEYWORDS: [_]str = [
	"fn", "let", "const", "def", "type", "export", "use", "if", "else", "for", "match", "switch",
	"case", "return", "break", "continue", "defer", "yield", "struct", "union", "enum", "true",
	"false", "null", "void", "done", "nullable", "as", "is", "abort", "assert", "alloc", "append",
	"insert", "delete", "free", "len", "offset", "size", "str", "bool", "int", "uint", "u8", "u16",
	"u32", "u64", "i8", "i16", "i32", "i64", "f32", "f64", "rune", "opaque", "never", "valist",
];

// Bindings visible before pos inside the function that contains it: `let`, `const`, parameters.
fn locals(f: *file, pos: size) []member = {
	let out: []member = [];
	let fnd: (*decl | void) = void;
	for (let i = 0z; i < len(f.decls); i += 1) {
		if (f.decls[i].kind == FN && f.decls[i].start <= pos) fnd = &f.decls[i];
	};
	const d = match (fnd) {
	case let d: *decl => yield d;
	case void => return out;
	};
	const m = f.mask;
	let q = d.name_at + len(d.name);
	let pd = 0z;
	let in_sig = true;
	for (q < pos && q < len(m)) {
		const c = m[q];
		if (is_start(c) && (q == 0 || !is_ident(m[q - 1]))) {
			const e = word_end(m, q);
			const w = strings::fromutf8_unsafe(f.src[q..e]);
			if (w == "let" || w == "const") {
				const n = skip_ws(m, e);
				if (n < len(m) && is_start(m[n])) {
					const ne = word_end(m, n);
					append(out, member { name = strings::fromutf8_unsafe(f.src[n..ne]), at = n })!;
					q = ne;
					continue;
				};
			} else if (in_sig && pd == 1) {
				const n = skip_ws(m, e);
				if (n < len(m) && m[n] == ':' && !(n + 1 < len(m) && m[n + 1] == ':')) {
					append(out, member { name = w, at = q })!;
				};
			};
			q = e;
			continue;
		};
		if (c == '(') {
			pd += 1;
		} else if (c == ')') {
			if (pd > 0) pd -= 1;
		} else if (c == '=' && pd == 0 && in_sig) {
			in_sig = false;
		};
		q += 1;
	};
	return out;
};

fn local_line(f: *file, at: size) str = {
	// `let x = ...` shows the whole statement, a parameter just `name: type`
	let b = at;
	for (b > 0 && (f.src[b - 1] == ' ' || f.src[b - 1] == '\t')) b -= 1;
	let ws = b;
	for (ws > 0 && is_ident(f.src[ws - 1])) ws -= 1;
	const kw = strings::fromutf8_unsafe(f.src[ws..b]);
	let e = at;
	if (kw == "let" || kw == "const") {
		for (e < len(f.src) && f.src[e] != ';' && f.src[e] != '\n') e += 1;
		return collapse(strings::fromutf8_unsafe(f.src[ws..e]));
	};
	let pd = 0z;
	for (e < len(f.src)) {
		const c = f.src[e];
		if (c == '(' || c == '[' || c == '{') {
			pd += 1;
		} else if (c == ')' || c == ']' || c == '}') {
			if (pd == 0) break;
			pd -= 1;
		} else if ((c == ',' && pd == 0) || c == ';') {
			break;
		};
		e += 1;
	};
	return collapse(strings::fromutf8_unsafe(f.src[at..e]));
};

// ---- lookup ----

fn module_hit(c: *ctx, u: *import_) (hit | void) = {
	const files = module_of(c, u);
	defer finish_all(files);
	if (len(files) == 0) return;
	let pick = &files[0];
	const want = fmt::asprintf("/{}.ha", u.path[len(u.path) - 1])!;
	defer free(want);
	for (let i = 0z; i < len(files); i += 1) {
		if (strings::hassuffix(files[i].path, want)) pick = &files[i];
	};
	const joined = strings::join("::", u.path...)!;
	defer free(joined);
	return hit {
		path = strings::dup(pick.path)!,
		at = 0,
		text = fmt::asprintf("module {}", joined)!,
	};
};

fn enum_hit(f: *file, d: *decl, name: str) (hit | void) = {
	for (let m .. d.members) {
		if (m.name == name) return hit {
			path = strings::dup(f.path)!,
			at = m.at,
			text = fmt::asprintf("{}::{}", d.name, name)!,
		};
	};
	return;
};

// Finds the declaration behind the name at pos. src is the editor's text of path.
export fn lookup(c: *ctx, path: str, src: []u8, pos: size) (hit | void) = {
	const pkg = package_of(path, src);
	defer finish_all(pkg);
	const cur = &pkg[0];
	const (parts, k) = match (chain_at(cur.mask, pos)) {
	case let r: ([]comp, size) => yield r;
	case void => return;
	};
	defer free(parts);
	let names: []str = [];
	defer free(names);
	for (let p .. parts) append(names, strings::fromutf8_unsafe(cur.src[p.a..p.b]))!;
	if (len(parts) == 1 && is_keyword(names[0])) return;

	if (len(parts) == 1) {
		const name = names[0];
		const ls = locals(cur, pos);
		defer free(ls);
		for (let i = len(ls); i > 0; i -= 1) {
			if (ls[i - 1].name == name) {
				return hit {
					path = strings::dup(path)!,
					at = ls[i - 1].at,
					text = local_line(cur, ls[i - 1].at),
				};
			};
		};
		match (find_decl(pkg, name, false)) {
		case let r: (size, size) =>
			return decl_hit(&pkg[r.0], &pkg[r.0].decls[r.1]);
		case void => void;
		};
		for (let fi = 0z; fi < len(pkg); fi += 1) {
			for (let i = 0z; i < len(pkg[fi].uses); i += 1) {
				const u = &pkg[fi].uses[i];
				let listed = u.wild;
				for (let n .. u.names) if (n == name) listed = true;
				if (listed) {
					const files = module_of(c, u);
					defer finish_all(files);
					match (find_decl(files, name, true)) {
					case let r: (size, size) =>
						return decl_hit(&files[r.0], &files[r.0].decls[r.1]);
					case void => void;
					};
				};
			};
		};
		for (let fi = 0z; fi < len(pkg); fi += 1) {
			match (find_import(&pkg[fi], name)) {
			case let u: *import_ => return module_hit(c, u);
			case void => void;
			};
		};
		return;
	};

	// qualified
	let imp: (*import_ | void) = void;
	for (let fi = 0z; fi < len(pkg) && imp is void; fi += 1) {
		imp = find_import(&pkg[fi], names[0]);
	};
	match (imp) {
	case let u: *import_ =>
		if (k == 0) return module_hit(c, u);
		const files = module_of(c, u);
		defer finish_all(files);
		const r = match (find_decl(files, names[1], true)) {
		case let r: (size, size) => yield r;
		case void => return;
		};
		const d = &files[r.0].decls[r.1];
		if (k == 1) return decl_hit(&files[r.0], d);
		if (k == 2 && len(names) > 2) return enum_hit(&files[r.0], d, names[2]);
		return;
	case void => void;
	};
	// Type::MEMBER inside the package
	match (find_decl(pkg, names[0], false)) {
	case let r: (size, size) =>
		const d = &pkg[r.0].decls[r.1];
		if (k == 0) return decl_hit(&pkg[r.0], d);
		return enum_hit(&pkg[r.0], d, names[1]);
	case void => return;
	};
};

// ---- completion ----

fn add_item(out: []item, label: str, detail: str, kind: u8) []item = {
	for (let i .. out) if (i.label == label) return out;
	append(out, item {
		label = strings::dup(label)!,
		detail = strings::dup(detail)!,
		kind = kind,
	})!;
	return out;
};

fn add_decls(out: []item, f: *file, exported_only: bool) []item = {
	for (let i = 0z; i < len(f.decls); i += 1) {
		const d = &f.decls[i];
		if (exported_only && !d.exported) continue;
		const det = short_detail(f, d);
		defer free(det);
		out = add_item(out, d.name, det, d.kind);
	};
	return out;
};

// Names that fit at pos: after `::` the members of a module or enum, otherwise everything in scope.
export fn complete(c: *ctx, path: str, src: []u8, pos: size) []item = {
	let out: []item = [];
	const pkg = package_of(path, src);
	defer finish_all(pkg);
	const cur = &pkg[0];
	const m = cur.mask;
	let a = if (pos > len(m)) len(m) else pos;
	for (a > 0 && is_ident(m[a - 1])) a -= 1;

	if (a >= 2 && m[a - 1] == ':' && m[a - 2] == ':') {
		let quals: []str = [];
		defer free(quals);
		let e = a - 2;
		for (true) {
			let s = e;
			for (s > 0 && is_ident(m[s - 1])) s -= 1;
			if (s == e) break;
			insert(quals[0], strings::fromutf8_unsafe(cur.src[s..e]))!;
			if (s >= 2 && m[s - 1] == ':' && m[s - 2] == ':') {
				e = s - 2;
			} else {
				break;
			};
		};
		if (len(quals) == 0) return out;
		let imp: (*import_ | void) = void;
		for (let fi = 0z; fi < len(pkg) && imp is void; fi += 1) {
			imp = find_import(&pkg[fi], quals[0]);
		};
		match (imp) {
		case let u: *import_ =>
			const files = module_of(c, u);
			defer finish_all(files);
			if (len(quals) == 1) {
				for (let i = 0z; i < len(files); i += 1) out = add_decls(out, &files[i], true);
			} else {
				match (find_decl(files, quals[1], true)) {
				case let r: (size, size) =>
					for (let mem .. files[r.0].decls[r.1].members) out = add_item(out, mem.name, "", ENUMVAL);
				case void => void;
				};
			};
		case void =>
			match (find_decl(pkg, quals[0], false)) {
			case let r: (size, size) =>
				for (let mem .. pkg[r.0].decls[r.1].members) out = add_item(out, mem.name, "", ENUMVAL);
			case void => void;
			};
		};
		return out;
	};

	const ls = locals(cur, pos);
	defer free(ls);
	for (let i = len(ls); i > 0; i -= 1) out = add_item(out, ls[i - 1].name, "", VAR);
	for (let i = 0z; i < len(pkg); i += 1) {
		out = add_decls(out, &pkg[i], false);
		for (let u .. pkg[i].uses) {
			out = add_item(out, u.alias, "module", MODULE);
			for (let n .. u.names) out = add_item(out, n, "", FN);
		};
	};
	for (let k .. KEYWORDS) out = add_item(out, k, "", KEYWORD);
	return out;
};
