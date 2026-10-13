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

// One level of indentation: a tab for Go, 2 spaces for web/data languages, otherwise 4 spaces.
export fn indent_unit(l: *const lang) str = {
	switch (l.name) {
	case "Go" =>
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
