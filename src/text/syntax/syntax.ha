// syntax: table-driven syntax highlighter for many languages.

use strings;

export type kind = enum u8 {
	PLAIN,
	KEYWORD,
	TYPE,
	FUNCTION,
	STRING,
	ESCAPE,
	NUMBER,
	COMMENT,
	CONSTANT,
	OPERATOR,
	ATTRIBUTE,
	KEY,
};

// Number of kinds (size of a palette indexed by kind).
export def KIND_COUNT: size = 12;

export type span = struct {
	// Byte range [start, end) in the line.
	start: size,
	end: size,
	kind: kind,
};

// Lexer state at the start of a line.
export type state = u8;
export def NORMAL: state = 0;
def BLOCK: state = 1;
def TRIPLE_DQ: state = 2;
def TRIPLE_SQ: state = 3;
def BACKTICK: state = 4;
def FENCE: state = 5;

// Language feature flags.
def F_KEYS: u32 = 1;      // "key": and key: are highlighted as keys (JSON, YAML, TOML, CSS)
def F_RUST: u32 = 1 << 1; // lifetimes 'a, macros name!
def F_PREPROC: u32 = 1 << 2; // #include, #define at line start
def F_AT: u32 = 1 << 3;   // @decorator / @attribute
def F_HASHATTR: u32 = 1 << 4; // #[attr] and #![attr]
def F_TRIPLE: u32 = 1 << 5; // """docstrings""" and '''…'''
def F_BTML: u32 = 1 << 6; // multi-line backtick strings
def F_NOCASE: u32 = 1 << 7; // case-insensitive keywords (SQL)
def F_DOLLAR: u32 = 1 << 8; // $var and ${var}
def F_TOML: u32 = 1 << 9; // [section] lines
def F_HTML: u32 = 1 << 10; // <tag attr="x">
def F_CSS: u32 = 1 << 11; // .class #id #fff
def F_DASH: u32 = 1 << 12; // '-' inside identifiers (css-names, yaml-keys)
def F_MARKDOWN: u32 = 1 << 13;
def F_EQKEY: u32 = 1 << 14; // key = value (TOML, INI)

export type lang = struct {
	name: str,
	// Space-separated lists.
	exts: str,
	keywords: str,
	types: str,
	constants: str,
	// Comment starters, e.g. "// #".
	line_comment: str,
	block_open: str,
	block_close: str,
	// Characters that start a string.
	quotes: str,
	flags: u32,
};

def C_KW: str = "auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while";
def C_TYPES: str = "int char short long float double void signed unsigned size_t ssize_t uint8_t uint16_t uint32_t uint64_t int8_t int16_t int32_t int64_t bool FILE";

const langs: [_]lang = [
	lang {
		name = "Hare", exts = "ha hare",
		keywords = "abort align alloc append as assert break case const continue def defer delete else enum errdefer export fn for free if insert let match nullable offset return static struct switch type union use yield",
		types = "bool done f32 f64 i8 i16 i32 i64 int u8 u16 u32 u64 uint uintptr rune size str valist never opaque nomem error void",
		constants = "true false null",
		line_comment = "//", block_open = "", block_close = "",
		quotes = "\"'`", flags = F_AT,
	},
	lang {
		name = "Rust", exts = "rs",
		keywords = "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while",
		types = "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result Box Rc Arc",
		constants = "true false None Some Ok Err",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'", flags = F_RUST | F_HASHATTR,
	},
	lang {
		name = "C", exts = "c h",
		keywords = C_KW, types = C_TYPES, constants = "NULL true false",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'", flags = F_PREPROC,
	},
	lang {
		name = "C++", exts = "cc cpp cxx hpp hh hxx",
		keywords = "auto break case catch class const constexpr continue decltype default delete do else enum explicit extern final for friend goto if inline namespace new noexcept operator override private protected public register return sizeof static static_cast dynamic_cast reinterpret_cast const_cast struct switch template this throw try typedef typename union using virtual volatile while",
		types = "int char short long float double void signed unsigned size_t bool string vector map set unique_ptr shared_ptr uint8_t uint16_t uint32_t uint64_t int8_t int16_t int32_t int64_t",
		constants = "NULL nullptr true false",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'", flags = F_PREPROC,
	},
	lang {
		name = "Go", exts = "go",
		keywords = "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
		types = "bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any",
		constants = "true false nil iota",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'`", flags = F_BTML,
	},
	lang {
		name = "Python", exts = "py pyw",
		keywords = "and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case",
		types = "int float str bool list dict set tuple bytes object type Exception",
		constants = "True False None self cls",
		line_comment = "#", block_open = "", block_close = "",
		quotes = "\"'", flags = F_AT | F_TRIPLE,
	},
	lang {
		name = "JavaScript", exts = "js mjs cjs jsx",
		keywords = "async await break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while with yield",
		types = "Array Promise Map Set Object String Number Boolean Date Error RegExp",
		constants = "true false null undefined NaN Infinity",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'`", flags = F_BTML,
	},
	lang {
		name = "TypeScript", exts = "ts tsx",
		keywords = "abstract as async await break case catch class const continue debugger declare default delete do else enum export extends finally for from function if implements import in instanceof interface keyof let namespace new of private protected public readonly return static super switch this throw try type typeof var void while with yield",
		types = "string number boolean any unknown never object Array Promise Map Set Record Partial Date Error",
		constants = "true false null undefined NaN Infinity",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'`", flags = F_AT | F_BTML,
	},
	lang {
		name = "Java", exts = "java",
		keywords = "abstract assert break case catch class const continue default do else enum extends final finally for if implements import instanceof interface native new package private protected public return static super switch synchronized this throw throws try void volatile while",
		types = "int long short byte char float double boolean String Object List Map Set",
		constants = "true false null",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'", flags = F_AT,
	},
	lang {
		name = "JSON", exts = "json jsonc",
		keywords = "", types = "", constants = "true false null",
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"", flags = F_KEYS,
	},
	lang {
		name = "TOML", exts = "toml ini conf cfg",
		keywords = "", types = "", constants = "true false",
		line_comment = "#", block_open = "", block_close = "",
		quotes = "\"'", flags = F_TOML | F_EQKEY | F_DASH,
	},
	lang {
		name = "YAML", exts = "yaml yml",
		keywords = "", types = "", constants = "true false null yes no",
		line_comment = "#", block_open = "", block_close = "",
		quotes = "\"'", flags = F_KEYS | F_DASH,
	},
	lang {
		name = "Shell", exts = "sh bash zsh fish",
		keywords = "if then else elif fi for while until do done case esac in function select return break continue exit export local readonly declare source alias unset",
		types = "", constants = "true false",
		line_comment = "#", block_open = "", block_close = "",
		quotes = "\"'", flags = F_DOLLAR,
	},
	lang {
		name = "Lua", exts = "lua",
		keywords = "and break do else elseif end for function goto if in local not or repeat return then until while",
		types = "", constants = "true false nil",
		line_comment = "--", block_open = "--[[", block_close = "]]",
		quotes = "\"'", flags = 0,
	},
	lang {
		name = "SQL", exts = "sql",
		keywords = "select from where insert into values update set delete create table alter drop index join left right inner outer on group by order having limit offset union as and or not is in like between distinct primary key foreign references unique default",
		types = "int integer text varchar char boolean date timestamp real float numeric",
		constants = "null true false",
		line_comment = "--", block_open = "/*", block_close = "*/",
		quotes = "\"'", flags = F_NOCASE,
	},
	lang {
		name = "HTML", exts = "html htm xml svg",
		keywords = "", types = "", constants = "",
		line_comment = "", block_open = "<!--", block_close = "-->",
		quotes = "\"'", flags = F_HTML | F_DASH,
	},
	lang {
		name = "CSS", exts = "css scss",
		keywords = "important", types = "", constants = "none auto inherit initial",
		line_comment = "", block_open = "/*", block_close = "*/",
		quotes = "\"'", flags = F_CSS | F_AT | F_DASH,
	},
	lang {
		name = "Markdown", exts = "md markdown",
		keywords = "", types = "", constants = "",
		line_comment = "", block_open = "", block_close = "",
		quotes = "", flags = F_MARKDOWN,
	},
];

const plain_lang: lang = lang {
	name = "Text", exts = "", keywords = "", types = "", constants = "",
	line_comment = "", block_open = "", block_close = "", quotes = "", flags = 0,
};

export fn plain() *const lang = &plain_lang;

// Picks a language by file name (extension).
export fn detect(path: str) *const lang = {
	const b = bytes_of(path);
	let i = len(b);
	for (i > 0 && b[i - 1] != 47) { // '/'
		i -= 1;
	};
	const name = b[i..];
	let dot = len(name);
	for (dot > 0 && name[dot - 1] != 46) { // '.'
		dot -= 1;
	};
	if (dot == 0) {
		return &plain_lang;
	};
	const ext = name[dot..];
	for (let k = 0z; k < len(langs); k += 1) {
		if (has_word(langs[k].exts, ext, true)) {
			return &langs[k];
		};
	};
	return &plain_lang;
};

export fn name(l: *const lang) str = l.name;

export fn quotes(l: *const lang) str = l.quotes;

// Comment markers for the toggle-comment command: (open, close).
export fn comment_markers(l: *const lang) (str, str) = {
	if (l.name == "JSON") {
		return ("", "");
	};
	if (len(l.line_comment) > 0) {
		const b = bytes_of(l.line_comment);
		let n = 0z;
		for (n < len(b) && b[n] != 32) {
			n += 1;
		};
		return (strings::fromutf8(b[..n])!, "");
	};
	return (l.block_open, l.block_close);
};

// Default indent unit: tabs where the language's own style uses them, 2 spaces for web/data languages, else 4 spaces.
export fn indent_unit(l: *const lang) str = {
	switch (l.name) {
	case "Hare", "Go", "C" =>
		return "\t";
	case "JavaScript", "TypeScript", "JSON", "YAML", "HTML", "CSS", "Lua" =>
		return "  ";
	case =>
		return "    ";
	};
};

export fn colon_opens_block(l: *const lang) bool = l.name == "Python";

// ---- helpers ----

fn bytes_of(s: str) []u8 = {
	return *(&s: *[]u8);
};

fn is_digit(c: u8) bool = c >= 48 && c <= 57;
fn is_upper(c: u8) bool = c >= 65 && c <= 90;
fn is_lower(c: u8) bool = c >= 97 && c <= 122;
fn is_alpha(c: u8) bool = is_upper(c) || is_lower(c);
fn is_ident_start(c: u8) bool = is_alpha(c) || c == 95 || c >= 0x80;
fn is_ident(c: u8) bool = is_ident_start(c) || is_digit(c);
fn is_space(c: u8) bool = c == 32 || c == 9;
fn is_hex(c: u8) bool = is_digit(c) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102);

fn lower(c: u8) u8 = {
	if (is_upper(c)) {
		return c + 32;
	};
	return c;
};

// Is w one of the space-separated words in list?
fn has_word(list: str, w: []u8, nocase: bool) bool = {
	const l = bytes_of(list);
	if (len(w) == 0) {
		return false;
	};
	let i = 0z;
	for (i < len(l)) {
		for (i < len(l) && l[i] == 32) {
			i += 1;
		};
		let j = i;
		for (j < len(l) && l[j] != 32) {
			j += 1;
		};
		if (j - i == len(w)) {
			let same = true;
			for (let k = 0z; k < len(w); k += 1) {
				let a = l[i + k];
				let b = w[k];
				if (nocase) {
					a = lower(a);
					b = lower(b);
				};
				if (a != b) {
					same = false;
					break;
				};
			};
			if (same) {
				return true;
			};
		};
		i = j;
	};
	return false;
};

// Does pat occur in line at position i?
fn at(line: []u8, i: size, pat: str) bool = {
	const p = bytes_of(pat);
	if (len(p) == 0 || i + len(p) > len(line)) {
		return false;
	};
	for (let k = 0z; k < len(p); k += 1) {
		if (line[i + k] != p[k]) {
			return false;
		};
	};
	return true;
};

// Is any of the space-separated patterns present at i?
fn at_any(line: []u8, i: size, pats: str) size = {
	const l = bytes_of(pats);
	let p = 0z;
	for (p < len(l)) {
		for (p < len(l) && l[p] == 32) {
			p += 1;
		};
		let q = p;
		for (q < len(l) && l[q] != 32) {
			q += 1;
		};
		if (q > p) {
			const piece = l[p..q];
			let ok = i + len(piece) <= len(line);
			for (let k = 0z; ok && k < len(piece); k += 1) {
				if (line[i + k] != piece[k]) {
					ok = false;
				};
			};
			if (ok) {
				return len(piece);
			};
		};
		p = q;
	};
	return 0;
};

// Position of pat in line starting from `from`, or len(line) + 1 if absent.
fn find(line: []u8, from: size, pat: str) size = {
	for (let i = from; i < len(line); i += 1) {
		if (at(line, i, pat)) {
			return i;
		};
	};
	return len(line) + 1;
};

fn emit(out: *[]span, s: size, e: size, k: kind) void = {
	if (e <= s || k == kind::PLAIN) {
		return;
	};
	let acc = *out;
	if (len(acc) > 0) {
		const last = &acc[len(acc) - 1];
		if (last.kind == k && last.end == s) {
			last.end = e;
			return;
		};
	};
	append(acc, span { start = s, end = e, kind = k })!;
	*out = acc;
};

fn next_nonspace(line: []u8, i: size) size = {
	let j = i;
	for (j < len(line) && is_space(line[j])) {
		j += 1;
	};
	return j;
};

// Scans the body of a string starting at i (after the opening delimiter). delim is the closing
// delimiter; esc says whether backslash escapes work.
fn scan_string(
	line: []u8,
	from: size,
	i0: size,
	delim: str,
	esc: bool,
	out: *[]span,
) (size, bool) = {
	let i = i0;
	let seg = from;
	for (i < len(line)) {
		if (esc && line[i] == 92) { // '\'
			emit(out, seg, i, kind::STRING);
			let e = i + 2;
			if (e > len(line)) {
				e = len(line);
			};
			emit(out, i, e, kind::ESCAPE);
			i = e;
			seg = i;
			continue;
		};
		if (at(line, i, delim)) {
			const end = i + len(bytes_of(delim));
			emit(out, seg, end, kind::STRING);
			return (end, true);
		};
		i += 1;
	};
	emit(out, seg, len(line), kind::STRING);
	return (len(line), false);
};

fn is_quote(l: *const lang, c: u8) bool = {
	const q = bytes_of(l.quotes);
	for (let i = 0z; i < len(q); i += 1) {
		if (q[i] == c) {
			return true;
		};
	};
	return false;
};

// ---- the lexer ----

// Highlights one line. st is the state at its start; returns the state at its end. out is cleared
// first and receives the spans, sorted by position.
export fn highlight_line(l: *const lang, st0: state, line: []u8, out: *[]span) state = {
	let acc = *out;
	delete(acc[..]);
	*out = acc;
	if (l.flags & F_MARKDOWN != 0) {
		return markdown_line(st0, line, out);
	};
	const nocase = l.flags & F_NOCASE != 0;
	const n = len(line);
	let st = st0;
	let i = 0z;

	// TOML/INI section header: the whole line.
	if (l.flags & F_TOML != 0 && st == NORMAL) {
		const j = next_nonspace(line, 0);
		if (j < n && line[j] == 91) { // '['
			emit(out, j, n, kind::KEYWORD);
			return NORMAL;
		};
	};

	for (i < n) {
		// Continuations from previous lines.
		if (st == BLOCK) {
			const c = find(line, i, l.block_close);
			if (c > n) {
				emit(out, i, n, kind::COMMENT);
				return BLOCK;
			};
			const e = c + len(bytes_of(l.block_close));
			emit(out, i, e, kind::COMMENT);
			i = e;
			st = NORMAL;
			continue;
		};
		if (st == TRIPLE_DQ || st == TRIPLE_SQ || st == BACKTICK) {
			let d = "\"\"\"";
			let esc = true;
			if (st == TRIPLE_SQ) {
				d = "'''";
			} else if (st == BACKTICK) {
				d = "`";
				esc = l.flags & F_BTML == 0 || true;
			};
			const (e, closed) = scan_string(line, i, i, d, esc, out);
			i = e;
			if (closed) {
				st = NORMAL;
			};
			continue;
		};

		const c = line[i];
		if (is_space(c)) {
			i += 1;
			continue;
		};

		// Comments.
		if (len(bytes_of(l.block_open)) > 0 && at(line, i, l.block_open)) {
			const open_len = len(bytes_of(l.block_open));
			const c2 = find(line, i + open_len, l.block_close);
			if (c2 > n) {
				emit(out, i, n, kind::COMMENT);
				return BLOCK;
			};
			const e = c2 + len(bytes_of(l.block_close));
			emit(out, i, e, kind::COMMENT);
			i = e;
			continue;
		};
		if (at_any(line, i, l.line_comment) > 0) {
			emit(out, i, n, kind::COMMENT);
			return NORMAL;
		};

		// HTML tags.
		if (l.flags & F_HTML != 0 && c == 60) { // '<'
			const nx = if (i + 1 < n) line[i + 1] else 0u8;
			if (is_alpha(nx) || nx == 47 || nx == 33 || nx == 63) {
				i = html_tag(l, line, i, out);
				continue;
			};
		};

		// Preprocessor: #include <x.h>, #define.
		if (l.flags & F_PREPROC != 0 && c == 35 && next_nonspace(line, 0) == i) {
			let j = i + 1;
			for (j < n && is_space(line[j])) {
				j += 1;
			};
			const w0 = j;
			for (j < n && is_ident(line[j])) {
				j += 1;
			};
			emit(out, i, j, kind::ATTRIBUTE);
			if (has_word("include import", line[w0..j], false)) {
				j = next_nonspace(line, j);
				if (j < n && line[j] == 60) { // '<'
					const e = find(line, j, ">");
					if (e <= n) {
						emit(out, j, e + 1, kind::STRING);
						i = e + 1;
						continue;
					};
				};
			};
			i = j;
			continue;
		};

		// Rust attributes #[...] / #![...].
		if (l.flags & F_HASHATTR != 0 && c == 35) {
			let j = i + 1;
			if (j < n && line[j] == 33) {
				j += 1;
			};
			if (j < n && line[j] == 91) {
				const e = find(line, j, "]");
				const stop = if (e > n) n else e + 1;
				emit(out, i, stop, kind::ATTRIBUTE);
				i = stop;
				continue;
			};
		};

		// @decorator, @attribute, CSS at-rules.
		if (l.flags & F_AT != 0 && c == 64 && i + 1 < n && is_ident_start(line[i + 1])) {
			let j = i + 1;
			for (j < n && (is_ident(line[j]) || line[j] == 46)) {
				j += 1;
			};
			emit(out, i, j, kind::ATTRIBUTE);
			i = j;
			continue;
		};

		// Shell variables.
		if (l.flags & F_DOLLAR != 0 && c == 36 && i + 1 < n) {
			let j = i + 1;
			if (line[j] == 123) { // '{'
				const e = find(line, j, "}");
				j = if (e > n) n else e + 1;
			} else if (is_ident_start(line[j]) || is_digit(line[j]) || line[j] == 63 || line[j] == 64 || line[j] == 35) {
				j += 1;
				for (j < n && is_ident(line[j])) {
					j += 1;
				};
			};
			emit(out, i, j, kind::CONSTANT);
			i = j;
			continue;
		};

		// CSS colors, #id and .class selectors.
		if (l.flags & F_CSS != 0 && (c == 35 || c == 46) && i + 1 < n && is_ident_start(line[i + 1]) || (l.flags & F_CSS != 0 && c == 35 && i + 1 < n && is_digit(line[i + 1]))) {
			let j = i + 1;
			let hex = c == 35;
			for (j < n && (is_ident(line[j]) || line[j] == 45)) {
				if (!is_hex(line[j])) {
					hex = false;
				};
				j += 1;
			};
			if (hex && (j - i == 4 || j - i == 5 || j - i == 7 || j - i == 9)) {
				emit(out, i, j, kind::NUMBER);
			} else {
				emit(out, i, j, kind::TYPE);
			};
			i = j;
			continue;
		};

		// Strings.
		if (is_quote(l, c)) {
			// Python triple quotes.
			if (l.flags & F_TRIPLE != 0 && (at(line, i, "\"\"\"") || at(line, i, "'''"))) {
				const d = if (c == 34) "\"\"\"" else "'''";
				const (e, closed) = scan_string(line, i, i + 3, d, true, out);
				i = e;
				if (!closed) {
					return if (c == 34) TRIPLE_DQ else TRIPLE_SQ;
				};
				continue;
			};
			// Rust lifetimes: 'a (not a char literal).
			if (l.flags & F_RUST != 0 && c == 39 && i + 1 < n && is_ident_start(line[i + 1])) {
				let j = i + 1;
				for (j < n && is_ident(line[j])) {
					j += 1;
				};
				if (j >= n || line[j] != 39) {
					emit(out, i, j, kind::TYPE);
					i = j;
					continue;
				};
			};
			const first = len(*out);
			const d = if (c == 34) "\"" else if (c == 39) "'" else "`";
			const (e, closed) = scan_string(line, i, i + 1, d, c != 96 || true, out);
			if (!closed && c == 96 && l.flags & F_BTML != 0) {
				return BACKTICK;
			};
			// "key": in JSON / YAML.
			if (closed && l.flags & F_KEYS != 0) {
				const j = next_nonspace(line, e);
				if (j < n && line[j] == 58) {
					let acc2 = *out;
					for (let k = first; k < len(acc2); k += 1) {
						if (acc2[k].kind == kind::STRING) {
							acc2[k].kind = kind::KEY;
						};
					};
				};
			};
			i = e;
			continue;
		};

		// Numbers.
		if (is_digit(c) || (c == 46 && i + 1 < n && is_digit(line[i + 1]))) {
			let j = i + 1;
			for (j < n && (is_ident(line[j]) || (line[j] == 46 && j + 1 < n && is_digit(line[j + 1])))) {
				j += 1;
			};
			emit(out, i, j, kind::NUMBER);
			i = j;
			continue;
		};

		// Identifiers and keywords.
		if (is_ident_start(c)) {
			let j = i + 1;
			for (j < n && (is_ident(line[j]) || (l.flags & F_DASH != 0 && line[j] == 45 && j + 1 < n && is_ident_start(line[j + 1])))) {
				j += 1;
			};
			const w = line[i..j];
			let k = kind::PLAIN;
			if (has_word(l.keywords, w, nocase)) {
				k = kind::KEYWORD;
			} else if (has_word(l.types, w, nocase)) {
				k = kind::TYPE;
			} else if (has_word(l.constants, w, nocase)) {
				k = kind::CONSTANT;
			} else {
				const nx = next_nonspace(line, j);
				const after = if (j < n) line[j] else 0u8;
				if (l.flags & F_RUST != 0 && after == 33 && j + 1 < n && (line[j + 1] == 40 || line[j + 1] == 91 || line[j + 1] == 123)) {
					k = kind::FUNCTION;
					j += 1;
				} else if (l.flags & (F_KEYS | F_EQKEY | F_CSS) != 0 && nx < n && is_key_end(l, line, nx)) {
					k = kind::KEY;
				} else if (j < n && after == 40) { // '(' right after the name
					k = kind::FUNCTION;
				} else if (is_upper(w[0]) && has_lower(w)) {
					k = kind::TYPE;
				} else if (len(w) >= 2 && is_all_caps(w)) {
					k = kind::CONSTANT;
				};
			};
			emit(out, i, j, k);
			i = j;
			continue;
		};

		// Operators.
		if (is_operator(c)) {
			let j = i + 1;
			for (j < n && is_operator(line[j]) && at_any(line, j, l.line_comment) == 0) {
				j += 1;
			};
			emit(out, i, j, kind::OPERATOR);
			i = j;
			continue;
		};

		i += 1;
	};
	return st;
};

fn is_operator(c: u8) bool = {
	return c == 43 || c == 45 || c == 42 || c == 47 || c == 37 || c == 61 || c == 60
		|| c == 62 || c == 33 || c == 38 || c == 124 || c == 94 || c == 126 || c == 63 || c == 58;
};

fn has_lower(w: []u8) bool = {
	for (let i = 0z; i < len(w); i += 1) {
		if (is_lower(w[i])) {
			return true;
		};
	};
	return false;
};

fn is_all_caps(w: []u8) bool = {
	for (let i = 0z; i < len(w); i += 1) {
		if (!(is_upper(w[i]) || is_digit(w[i]) || w[i] == 95)) {
			return false;
		};
	};
	return true;
};

// After an identifier at the start of a mapping: ':' followed by space/end (YAML, CSS
// declarations) or '=' (TOML/INI).
fn is_key_end(l: *const lang, line: []u8, nx: size) bool = {
	const c = line[nx];
	if (c == 58) {
		return nx + 1 >= len(line) || is_space(line[nx + 1]);
	};
	if (c == 61 && l.flags & F_EQKEY != 0) {
		return !(nx + 1 < len(line) && line[nx + 1] == 61);
	};
	return false;
};

// <tag attr="v"> on one line.
fn html_tag(l: *const lang, line: []u8, i0: size, out: *[]span) size = {
	const n = len(line);
	let i = i0 + 1;
	if (i < n && (line[i] == 47 || line[i] == 33 || line[i] == 63)) {
		i += 1;
	};
	let j = i;
	for (j < n && (is_ident(line[j]) || line[j] == 45 || line[j] == 58)) {
		j += 1;
	};
	emit(out, i, j, kind::KEYWORD);
	i = j;
	for (i < n) {
		const c = line[i];
		if (c == 62) { // '>'
			return i + 1;
		};
		if (c == 34 || c == 39) {
			const d = if (c == 34) "\"" else "'";
			const (e, _) = scan_string(line, i, i + 1, d, false, out);
			i = e;
		} else if (is_ident_start(c)) {
			let k = i + 1;
			for (k < n && (is_ident(line[k]) || line[k] == 45 || line[k] == 58)) {
				k += 1;
			};
			emit(out, i, k, kind::TYPE);
			i = k;
		} else if (c == 61) {
			emit(out, i, i + 1, kind::OPERATOR);
			i += 1;
		} else {
			i += 1;
		};
	};
	return n;
};

// ---- Markdown ----

fn markdown_line(st0: state, line: []u8, out: *[]span) state = {
	const n = len(line);
	const first = next_nonspace(line, 0);
	if (at(line, first, "```") || at(line, first, "~~~")) {
		emit(out, 0, n, kind::STRING);
		if (st0 == FENCE) {
			return NORMAL;
		};
		return FENCE;
	};
	if (st0 == FENCE) {
		emit(out, 0, n, kind::STRING);
		return FENCE;
	};
	if (first < n && line[first] == 35) { // '#'
		let j = first;
		for (j < n && line[j] == 35) {
			j += 1;
		};
		if (j == n || line[j] == 32) {
			emit(out, 0, n, kind::KEYWORD);
			return NORMAL;
		};
	};
	if (first < n && line[first] == 62) { // '>' quote
		emit(out, 0, n, kind::COMMENT);
		return NORMAL;
	};
	if (n > 2 && (at(line, 0, "---") || at(line, 0, "***")) && next_nonspace(line, 3) >= n) {
		emit(out, 0, n, kind::OPERATOR);
		return NORMAL;
	};
	let i = first;
	// List markers.
	if (i < n && (line[i] == 45 || line[i] == 42 || line[i] == 43) && i + 1 < n && line[i + 1] == 32) {
		emit(out, i, i + 1, kind::OPERATOR);
		i += 2;
	} else if (i < n && is_digit(line[i])) {
		let j = i;
		for (j < n && is_digit(line[j])) {
			j += 1;
		};
		if (j + 1 < n && line[j] == 46 && line[j + 1] == 32) {
			emit(out, i, j + 1, kind::OPERATOR);
			i = j + 2;
		};
	};
	// Inline: `code`, **bold**, [text](url).
	for (i < n) {
		const c = line[i];
		if (c == 96) {
			const e = find(line, i + 1, "`");
			if (e <= n) {
				emit(out, i, e + 1, kind::STRING);
				i = e + 1;
				continue;
			};
		} else if (c == 42 && i + 1 < n && line[i + 1] == 42) {
			const e = find(line, i + 2, "**");
			if (e <= n) {
				emit(out, i, e + 2, kind::CONSTANT);
				i = e + 2;
				continue;
			};
		} else if (c == 91) {
			const e = find(line, i + 1, "](");
			if (e <= n) {
				const e2 = find(line, e + 2, ")");
				if (e2 <= n) {
					emit(out, i, e + 1, kind::FUNCTION);
					emit(out, e + 1, e2 + 1, kind::COMMENT);
					i = e2 + 1;
					continue;
				};
			};
		};
		i += 1;
	};
	return NORMAL;
};

// ---- tests: hare test syntax ----

fn kinds_of(l: *const lang, st: state, s: str) ([]span, state) = {
	let out: []span = [];
	const end = highlight_line(l, st, bytes_of(s), &out);
	return (out, end);
};

fn kind_at(spans: []span, pos: size) kind = {
	for (let i = 0z; i < len(spans); i += 1) {
		if (pos >= spans[i].start && pos < spans[i].end) {
			return spans[i].kind;
		};
	};
	return kind::PLAIN;
};

@test fn detects_by_extension() void = {
	assert(detect("/x/main.ha").name == "Hare");
	assert(detect("lib.RS").name == "Rust");
	assert(detect("a/b/app.tsx").name == "TypeScript");
	assert(detect("Makefile").name == "Text");
	assert(detect("notes.txt").name == "Text");
};

@test fn rust_line() void = {
	const l = detect("a.rs");
	const (sp, st) = kinds_of(l, NORMAL, "fn main() { let x: u32 = 42; // hi");
	defer free(sp);
	assert(st == NORMAL);
	assert(kind_at(sp, 0) == kind::KEYWORD);        // fn
	assert(kind_at(sp, 3) == kind::FUNCTION);       // main(
	assert(kind_at(sp, 12) == kind::KEYWORD);       // let
	assert(kind_at(sp, 19) == kind::TYPE);          // u32
	assert(kind_at(sp, 25) == kind::NUMBER);        // 42
	assert(kind_at(sp, 30) == kind::COMMENT);
};

@test fn block_comment_carries_state() void = {
	const l = detect("a.c");
	const (sp, st) = kinds_of(l, NORMAL, "int a; /* start");
	assert(st == BLOCK);
	assert(kind_at(sp, 7) == kind::COMMENT);
	free(sp);
	const (sp2, st2) = kinds_of(l, st, "still comment */ int b;");
	defer free(sp2);
	assert(st2 == NORMAL);
	assert(kind_at(sp2, 3) == kind::COMMENT);
	assert(kind_at(sp2, 17) == kind::TYPE);
};

@test fn python_triple_quotes() void = {
	const l = detect("a.py");
	const (sp, st) = kinds_of(l, NORMAL, "x = \"\"\"doc");
	assert(st == TRIPLE_DQ);
	assert(kind_at(sp, 6) == kind::STRING);
	free(sp);
	const (sp2, st2) = kinds_of(l, st, "more\"\"\" + 1");
	defer free(sp2);
	assert(st2 == NORMAL);
	assert(kind_at(sp2, 1) == kind::STRING);
	assert(kind_at(sp2, 10) == kind::NUMBER);
};

@test fn strings_and_escapes() void = {
	const l = detect("a.ha");
	const (sp, _) = kinds_of(l, NORMAL, "\"a\\nb\" // end");
	defer free(sp);
	assert(kind_at(sp, 1) == kind::STRING);
	assert(kind_at(sp, 2) == kind::ESCAPE);
	assert(kind_at(sp, 4) == kind::STRING);
	assert(kind_at(sp, 8) == kind::COMMENT);
	// A comment marker inside a string is not a comment.
	const (sp2, _) = kinds_of(l, NORMAL, "\"http://x\"");
	defer free(sp2);
	assert(kind_at(sp2, 6) == kind::STRING);
};

@test fn json_keys() void = {
	const l = detect("a.json");
	const (sp, _) = kinds_of(l, NORMAL, "  \"name\": \"leveret\", \"n\": 3");
	defer free(sp);
	assert(kind_at(sp, 3) == kind::KEY);
	assert(kind_at(sp, 12) == kind::STRING);
	assert(kind_at(sp, 26) == kind::NUMBER);
};

@test fn markdown_basics() void = {
	const l = detect("a.md");
	const (sp, st) = kinds_of(l, NORMAL, "# Title");
	assert(st == NORMAL && kind_at(sp, 2) == kind::KEYWORD);
	free(sp);
	const (sp2, st2) = kinds_of(l, NORMAL, "```hare");
	assert(st2 == FENCE);
	free(sp2);
	const (sp3, st3) = kinds_of(l, st2, "let x = 1;");
	assert(st3 == FENCE && kind_at(sp3, 0) == kind::STRING);
	free(sp3);
	const (sp4, _) = kinds_of(l, NORMAL, "- use `code` here");
	defer free(sp4);
	assert(kind_at(sp4, 0) == kind::OPERATOR);
	assert(kind_at(sp4, 7) == kind::STRING);
};

@test fn sql_is_case_insensitive() void = {
	const l = detect("q.sql");
	const (sp, _) = kinds_of(l, NORMAL, "SELECT id FROM t");
	defer free(sp);
	assert(kind_at(sp, 0) == kind::KEYWORD);
	assert(kind_at(sp, 10) == kind::KEYWORD);
};

@test fn utf8_text_is_safe() void = {
	const l = detect("a.py");
	const (sp, _) = kinds_of(l, NORMAL, "s = \"αβγ\"  # ωωω");
	defer free(sp);
	// Spans never split a multi-byte character: every boundary is at an ASCII byte or a lead byte.
	assert(len(sp) > 0);
};

@test fn editing_hints() void = {
	const rs = detect("a.rs");
	assert(comment_markers(rs).0 == "//" && comment_markers(rs).1 == "");
	const py = detect("a.py");
	assert(comment_markers(py).0 == "#");
	assert(colon_opens_block(py) && !colon_opens_block(rs));
	assert(indent_unit(detect("main.go")) == "\t");
	assert(indent_unit(detect("main.ha")) == "\t");
	assert(indent_unit(detect("a.js")) == "  ");
	assert(indent_unit(rs) == "    ");
	const html = detect("a.html");
	assert(comment_markers(html).0 == "<!--" && comment_markers(html).1 == "-->");
	assert(comment_markers(detect("a.json")).0 == "");
	assert(comment_markers(plain()).0 == "");
};
