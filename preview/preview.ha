// Turns Markdown, CSV and JSON into a flat list of blocks for the preview pane. No drawing here.

use ascii;
use fmt;
use strings;

// Past this the preview stops: laying out every word of a huge file would stall typing.
export def MAX_BYTES: size = 512 * 1024;
export def MAX_ROWS: size = 500;
def MAX_COLS: size = 32;
def MAX_INDENT: size = 40;

export type kind = enum u8 {
	NONE,
	MARKDOWN,
	CSV,
	TSV,
	JSON,
	SVG,
};

export def BOLD: u8 = 1;
export def ITALIC: u8 = 2;
export def CODE: u8 = 4;
export def LINK: u8 = 8;
export def STRIKE: u8 = 16;

// A run of text in one style. "\n" alone is a forced line break.
export type span = struct {
	text: str,
	style: u8,
};

export type bkind = enum u8 {
	PARA,
	HEADING,
	ITEM,
	QUOTE,
	CODEBLOCK,
	RULE,
	ROW,
	IMAGE,
};

export type block = struct {
	kind: bkind,
	// heading 1..6, list or quote depth
	level: u8,
	// source line, from 0
	line: size,
	centered: bool,
	// first row of a table
	head: bool,
	// wanted picture width in points, 0 for its own
	width: u32,
	// bullet or number of a list item
	marker: str,
	spans: []span,
	cells: [][]span,
	// code, or the path of a picture
	text: str,
	lang: str,
};

export fn kind_of(path: str) kind = {
	const b = strings::toutf8(path);
	let i = len(b);
	for (i > 0 && b[i - 1] != '.' && b[i - 1] != '/') {
		i -= 1;
	};
	if (i == 0 || b[i - 1] != '.') return kind::NONE;
	const ext = ascii::strlower(strings::fromutf8_unsafe(b[i..]))!;
	defer free(ext);
	return switch (ext) {
	case "md", "markdown", "mdown", "mkd" => yield kind::MARKDOWN;
	case "csv" => yield kind::CSV;
	case "tsv" => yield kind::TSV;
	case "json" => yield kind::JSON;
	case "svg" => yield kind::SVG;
	case => yield kind::NONE;
	};
};

// SVG is a picture, the GUI draws it from the source.
export fn parse(k: kind, src: []u8) []block = {
	let out: []block = [];
	if (len(src) > MAX_BYTES) {
		note(&out, "The file is too large to preview.");
		return out;
	};
	switch (k) {
	case kind::MARKDOWN => markdown(&out, src);
	case kind::CSV => table(&out, src, ',');
	case kind::TSV => table(&out, src, '\t');
	case kind::JSON => json(&out, src);
	case kind::SVG, kind::NONE => void;
	};
	return out;
};

export fn finish(blocks: []block) void = {
	for (let b .. blocks) {
		free(b.marker);
		free(b.text);
		free(b.lang);
		free_spans(b.spans);
		for (let c .. b.cells) free_spans(c);
		free(b.cells);
	};
	free(blocks);
};

fn free_spans(v: []span) void = {
	for (let s .. v) free(s.text);
	free(v);
};

fn new_block(k: bkind, line: size) block = block {
	kind = k, level = 0, line = line, centered = false, head = false, width = 0,
	marker = strings::dup("")!, spans = [], cells = [],
	text = strings::dup("")!, lang = strings::dup("")!,
};

fn set(dst: *str, v: str) void = {
	free(*dst);
	*dst = strings::dup(v)!;
};

fn push(out: *[]block, b: block) void = {
	let v = *out;
	append(v, b)!;
	*out = v;
};

fn note(out: *[]block, msg: str) void = {
	let b = new_block(bkind::PARA, 0);
	append(b.spans, span { text = strings::dup(msg)!, style = ITALIC })!;
	push(out, b);
};

fn str_of(b: []u8) str = strings::fromutf8_unsafe(b);

// ---- tables ----

// One record; returns the offset after it. Quoted fields may hold separators and newlines.
fn record(src: []u8, at: size, sep: u8, cells: *[][]span) size = {
	let out = *cells;
	let field: []u8 = [];
	defer free(field);
	let quoted = false;
	let i = at;
	for (i < len(src); i += 1) {
		const c = src[i];
		if (quoted) {
			if (c != '"') {
				append(field, if (c == '\n') ' ' else c)!;
			} else if (i + 1 < len(src) && src[i + 1] == '"') {
				append(field, '"')!;
				i += 1;
			} else {
				quoted = false;
			};
		} else if (c == '"' && len(field) == 0) {
			quoted = true;
		} else if (c == sep) {
			add_cell(&out, field);
			delete(field[..]);
		} else if (c == '\n') {
			i += 1;
			break;
		} else if (c != '\r') {
			append(field, c)!;
		};
	};
	add_cell(&out, field);
	*cells = out;
	return i;
};

fn add_cell(cells: *[][]span, text: []u8) void = {
	let v = *cells;
	if (len(v) >= MAX_COLS) return;
	let c: []span = [];
	append(c, span { text = strings::dup(str_of(text))!, style = 0 })!;
	append(v, c)!;
	*cells = v;
};

fn table(out: *[]block, src: []u8, sep: u8) void = {
	let at = 0z;
	let row = 0z;
	for (at < len(src); row += 1) {
		if (row == MAX_ROWS) {
			note(out, "Only the first 500 rows are shown.");
			return;
		};
		let b = new_block(bkind::ROW, row);
		b.head = row == 0;
		at = record(src, at, sep, &b.cells);
		push(out, b);
	};
};

// ---- json ----

// Re-indents the tokens as they are, so numbers and key order stay exactly as written
// and a broken file still shows.
fn json(out: *[]block, src: []u8) void = {
	let text: []u8 = [];
	defer free(text);
	let depth = 0z;
	let instr = false;
	for (let i = 0z; i < len(src); i += 1) {
		const c = src[i];
		if (instr) {
			append(text, c)!;
			if (c == '\\' && i + 1 < len(src)) {
				i += 1;
				append(text, src[i])!;
			} else if (c == '"' || c == '\n') {
				instr = false;
			};
			continue;
		};
		switch (c) {
		case ' ', '\t', '\r', '\n' => void;
		case '"' =>
			instr = true;
			append(text, c)!;
		case '{', '[' =>
			append(text, c)!;
			let j = i + 1;
			for (j < len(src) && ascii::isspace(src[j]: rune)) j += 1;
			// {} and [] stay on one line
			if (j < len(src) && (src[j] == '}' || src[j] == ']')) {
				append(text, src[j])!;
				i = j;
			} else {
				depth += 1;
				newline(&text, depth);
			};
		case '}', ']' =>
			if (depth > 0) depth -= 1;
			newline(&text, depth);
			append(text, c)!;
		case ',' =>
			append(text, c)!;
			newline(&text, depth);
		case ':' =>
			append(text, [':', ' ']...)!;
		case =>
			append(text, c)!;
		};
	};
	let b = new_block(bkind::CODEBLOCK, 0);
	set(&b.lang, "json");
	set(&b.text, str_of(text));
	push(out, b);
};

fn newline(text: *[]u8, depth: size) void = {
	let v = *text;
	append(v, '\n')!;
	const n = if (depth > MAX_INDENT) MAX_INDENT else depth;
	for (let i = 0z; i < n; i += 1) append(v, [' ', ' ']...)!;
	*text = v;
};

// ---- markdown: blocks ----

fn split_lines(src: []u8) [][]u8 = {
	let out: [][]u8 = [];
	let start = 0z;
	for (let i = 0z; i <= len(src); i += 1) {
		if (i < len(src) && src[i] != '\n') continue;
		let end = i;
		if (end > start && src[end - 1] == '\r') end -= 1;
		append(out, src[start..end])!;
		start = i + 1;
	};
	return out;
};

fn indent_of(l: []u8) size = {
	let n = 0z;
	for (let c .. l) {
		if (c == ' ') n += 1
		else if (c == '\t') n += 4
		else break;
	};
	return n;
};

fn trim(l: []u8) []u8 = {
	let a = 0z;
	let b = len(l);
	for (a < b && (l[a] == ' ' || l[a] == '\t')) a += 1;
	for (b > a && (l[b - 1] == ' ' || l[b - 1] == '\t')) b -= 1;
	return l[a..b];
};

fn starts(l: []u8, p: str) bool = strings::hasprefix(str_of(l), p);

fn fence_of(l: []u8) str = {
	const t = trim(l);
	if (starts(t, "```")) return "```";
	if (starts(t, "~~~")) return "~~~";
	return "";
};

fn is_rule(t: []u8) bool = {
	if (len(t) < 3 || (t[0] != '-' && t[0] != '*' && t[0] != '_')) return false;
	let n = 0z;
	for (let c .. t) {
		if (c == t[0]) n += 1
		else if (c != ' ') return false;
	};
	return n >= 3;
};

fn heading_of(t: []u8) u8 = {
	let n = 0z;
	for (n < len(t) && t[n] == '#') n += 1;
	if (n == 0 || n > 6 || (n < len(t) && t[n] != ' ')) return 0;
	return n: u8;
};

// Length of "- " or "12. " at the start of a trimmed line, 0 when it is not a list item.
fn marker_len(t: []u8) size = {
	if (len(t) >= 2 && (t[0] == '-' || t[0] == '*' || t[0] == '+') && t[1] == ' ') return 2;
	let n = 0z;
	for (n < len(t) && n < 9 && ascii::isdigit(t[n]: rune)) n += 1;
	if (n > 0 && n + 1 < len(t) && (t[n] == '.' || t[n] == ')') && t[n + 1] == ' ') return n + 2;
	return 0;
};

// |---|:--:| under the header row
fn is_divider(t: []u8) bool = {
	let dash = false;
	let bar = false;
	for (let c .. t) {
		switch (c) {
		case '-' => dash = true;
		case '|' => bar = true;
		case ':', ' ', '\t' => void;
		case => return false;
		};
	};
	return dash && bar;
};

fn has_bar(t: []u8) bool = {
	for (let c .. t) if (c == '|') return true;
	return false;
};

fn row(t: []u8, line: size) block = {
	let b = new_block(bkind::ROW, line);
	let s = t;
	if (len(s) > 0 && s[0] == '|') s = s[1..];
	if (len(s) > 0 && s[len(s) - 1] == '|') s = s[..len(s) - 1];
	let start = 0z;
	for (let i = 0z; i <= len(s); i += 1) {
		if (i < len(s) && (s[i] != '|' || (i > 0 && s[i - 1] == '\\'))) continue;
		if (len(b.cells) < MAX_COLS) append(b.cells, inline(trim(s[start..i]), 0))!;
		start = i + 1;
	};
	return b;
};

type md = struct {
	out: *[]block,
	// text of the paragraph, item or quote being collected
	text: []u8,
	open: (block | void),
	centered: bool,
};

fn flush(m: *md) void = {
	match (m.open) {
	case let b: block =>
		let full = b;
		full.spans = inline(m.text, 0);
		push(m.out, full);
		m.open = void;
	case void => void;
	};
	delete(m.text[..]);
};

fn begin(m: *md, k: bkind, line: size) block = {
	flush(m);
	let b = new_block(k, line);
	b.centered = m.centered;
	return b;
};

// Two trailing spaces or a backslash force a line break.
fn feed(m: *md, l: []u8) void = {
	let t = trim(l);
	const hard = strings::hassuffix(str_of(l), "  ") || strings::hassuffix(str_of(t), "\\");
	if (len(t) > 0 && t[len(t) - 1] == '\\') t = t[..len(t) - 1];
	if (len(m.text) > 0 && m.text[len(m.text) - 1] != '\n') append(m.text, ' ')!;
	append(m.text, t...)!;
	if (hard) append(m.text, '\n')!;
};

fn markdown(out: *[]block, src: []u8) void = {
	const lines = split_lines(src);
	defer free(lines);
	let m = md { out = out, text = [], open = void, centered = false };
	defer free(m.text);

	let i = 0z;
	// front matter reads better as it is
	if (len(lines) > 0 && str_of(lines[0]) == "---") {
		for (let j = 1z; j < len(lines); j += 1) {
			if (str_of(lines[j]) != "---") continue;
			code_block(&m, lines[1..j], 0, "yaml", 0);
			i = j + 1;
			break;
		};
	};

	for (i < len(lines); i += 1) {
		const l = lines[i];
		const t = trim(l);
		const ind = indent_of(l);

		const fence = fence_of(l);
		if (fence != "") {
			let j = i + 1;
			for (j < len(lines) && !starts(trim(lines[j]), fence)) j += 1;
			code_block(&m, lines[i + 1..j], i, str_of(trim(t[3..])), ind);
			i = j;
			continue;
		};
		if (starts(t, "<!--")) {
			flush(&m);
			for (i + 1 < len(lines) && !strings::contains(str_of(lines[i]), "-->")) i += 1;
			continue;
		};
		if (len(t) == 0) {
			flush(&m);
			continue;
		};
		if (t[0] == '<' && len(t) > 1 && (ascii::isalpha(t[1]: rune) || t[1] == '/')) {
			flush(&m);
			html(&m, t, i);
			continue;
		};
		const level = heading_of(t);
		if (level > 0) {
			let b = begin(&m, bkind::HEADING, i);
			b.level = level;
			b.spans = inline(trim(strings::toutf8(strings::rtrim(str_of(t[level..]), '#', ' '))), 0);
			push(m.out, b);
			continue;
		};
		// "===" or "---" under a paragraph makes it a heading
		if (m.open is block && (m.open as block).kind == bkind::PARA && (t[0] == '=' || t[0] == '-') && only(t, t[0])) {
			let b = m.open as block;
			b.kind = bkind::HEADING;
			b.level = if (t[0] == '=') 1u8 else 2u8;
			m.open = b;
			flush(&m);
			continue;
		};
		if (is_rule(t)) {
			push(m.out, begin(&m, bkind::RULE, i));
			continue;
		};
		if (has_bar(t) && i + 1 < len(lines) && is_divider(trim(lines[i + 1]))) {
			flush(&m);
			let h = row(t, i);
			h.head = true;
			push(m.out, h);
			let j = i + 2;
			for (j < len(lines) && has_bar(trim(lines[j])); j += 1) {
				push(m.out, row(trim(lines[j]), j));
			};
			i = j - 1;
			continue;
		};
		if (t[0] == '>') {
			let depth = 0u8;
			let rest = t;
			for (len(rest) > 0 && rest[0] == '>') {
				rest = trim(rest[1..]);
				if (depth < 6) depth += 1;
			};
			// GitHub's "[!NOTE]" lines
			let label: []u8 = [];
			if (starts(rest, "[!") && rest[len(rest) - 1] == ']') {
				label = rest[2..len(rest) - 1];
			};
			const same = m.open is block && (m.open as block).kind == bkind::QUOTE
				&& (m.open as block).level == depth && len(rest) > 0;
			if (!same) {
				let b = begin(&m, bkind::QUOTE, i);
				b.level = depth;
				m.open = b;
			};
			if (len(label) > 0) {
				append(m.text, ['*', '*']...)!;
				append(m.text, label...)!;
				append(m.text, ['*', '*', '\n']...)!;
			} else {
				feed(&m, rest);
			};
			continue;
		};
		const ml = marker_len(t);
		if (ml > 0) {
			let b = begin(&m, bkind::ITEM, i);
			b.level = if (ind / 2 > 6) 6u8 else (ind / 2): u8;
			let rest = trim(t[ml..]);
			if (starts(rest, "[ ] ")) {
				set(&b.marker, "☐");
				rest = rest[4..];
			} else if (starts(rest, "[x] ") || starts(rest, "[X] ")) {
				set(&b.marker, "☑");
				rest = rest[4..];
			} else if (ml == 2) {
				set(&b.marker, "•");
			} else {
				set(&b.marker, str_of(t[..ml - 1]));
			};
			m.open = b;
			feed(&m, rest);
			continue;
		};
		if (ind >= 4 && m.open is void) {
			let j = i;
			for (j < len(lines) && len(trim(lines[j])) > 0 && indent_of(lines[j]) >= 4) j += 1;
			code_block(&m, lines[i..j], i, "", 4);
			i = j - 1;
			continue;
		};
		if (m.open is void) {
			m.open = begin(&m, bkind::PARA, i);
		};
		feed(&m, l);
	};
	flush(&m);
};

fn only(t: []u8, c: u8) bool = {
	for (let x .. t) if (x != c) return false;
	return true;
};

fn code_block(m: *md, lines: [][]u8, line: size, lang: str, strip: size) void = {
	let text: []u8 = [];
	defer free(text);
	for (let i = 0z; i < len(lines); i += 1) {
		let l = lines[i];
		let n = 0z;
		for (n < strip && n < len(l) && l[n] == ' ') n += 1;
		if (i > 0) append(text, '\n')!;
		append(text, l[n..]...)!;
	};
	let b = begin(m, bkind::CODEBLOCK, line);
	let words = strings::tokenize(lang, " ");
	match (strings::next_token(&words)) {
	case let w: str => set(&b.lang, w);
	case done => void;
	};
	set(&b.text, str_of(text));
	push(m.out, b);
};

// ---- html, the little that READMEs use ----

fn tag_name(tag: str) str = {
	const b = strings::toutf8(tag);
	let i = 0z;
	if (i < len(b) && b[i] == '/') i += 1;
	const from = i;
	for (i < len(b) && ascii::isalnum(b[i]: rune)) i += 1;
	return str_of(b[from..i]);
};

// Value of name="..." inside a tag, "" when there is none.
fn attr(tag: str, name: str) str = {
	const b = strings::toutf8(tag);
	const n = strings::toutf8(name);
	for (let i = 1z; i + len(n) + 2 < len(b); i += 1) {
		if (b[i - 1] != ' ' || !strings::hasprefix(str_of(b[i..]), name)) continue;
		let j = i + len(n);
		if (b[j] != '=') continue;
		j += 1;
		const q = b[j];
		if (q != '"' && q != '\'') continue;
		j += 1;
		const from = j;
		for (j < len(b) && b[j] != q) j += 1;
		return str_of(b[from..j]);
	};
	return "";
};

fn picture(m: *md, src: str, alt: str, width: str, line: size) void = {
	// nothing is downloaded: a remote picture is only named
	if (strings::contains(src, "://")) {
		let b = begin(m, bkind::PARA, line);
		append(b.spans, span {
			text = fmt::asprintf("[{}]", if (len(alt) > 0) alt else "image")!,
			style = ITALIC,
		})!;
		push(m.out, b);
		return;
	};
	let b = begin(m, bkind::IMAGE, line);
	set(&b.text, src);
	append(b.spans, span { text = strings::dup(alt)!, style = ITALIC })!;
	for (let c .. strings::toutf8(width)) {
		if (!ascii::isdigit(c: rune) || b.width > 10000) break;
		b.width = b.width * 10 + (c - '0'): u32;
	};
	push(m.out, b);
};

fn html(m: *md, t: []u8, line: size) void = {
	let text: []u8 = [];
	defer free(text);
	let level = 0u8;
	let closes = false;
	let i = 0z;
	for (i < len(t)) {
		if (t[i] != '<') {
			append(text, t[i])!;
			i += 1;
			continue;
		};
		let j = i + 1;
		for (j < len(t) && t[j] != '>') j += 1;
		const tag = str_of(t[i + 1..j]);
		const closing = strings::hasprefix(tag, "/");
		const name = tag_name(tag);
		if (name == "img") {
			picture(m, attr(tag, "src"), attr(tag, "alt"), attr(tag, "width"), line);
		} else if (name == "div" || name == "p" || name == "center") {
			if (closing) {
				closes = true;
			} else if (name == "center" || attr(tag, "align") == "center") {
				m.centered = true;
			};
		} else if (len(name) == 2 && strings::hasprefix(name, "h")) {
			const d = strings::toutf8(name)[1];
			if (d >= '1' && d <= '6') {
				level = d - '0';
				if (!closing && attr(tag, "align") == "center") m.centered = true;
			};
		} else {
			// <b>, <kbd>, <a> and friends are left to the inline pass
			append(text, t[i..if (j < len(t)) j + 1 else j]...)!;
		};
		i = j + 1;
	};
	if (len(trim(text)) > 0) {
		let b = begin(m, if (level > 0) bkind::HEADING else bkind::PARA, line);
		b.level = level;
		b.spans = inline(trim(text), 0);
		if (len(b.spans) > 0) {
			push(m.out, b);
		} else {
			free(b.marker);
			free(b.text);
			free(b.lang);
		};
	};
	if (closes) m.centered = false;
};

// ---- markdown: inline ----

type spans = struct {
	out: []span,
	cur: []u8,
	style: u8,
};

fn cut(s: *spans, style: u8) void = {
	if (len(s.cur) > 0) {
		append(s.out, span { text = strings::dup(str_of(s.cur))!, style = s.style })!;
		delete(s.cur[..]);
	};
	s.style = style;
};

fn find(t: []u8, from: size, what: str) (size | void) = {
	for (let i = from; i + len(what) <= len(t); i += 1) {
		if (strings::hasprefix(str_of(t[i..]), what)) return i;
	};
};

fn alnum_at(t: []u8, i: size) bool = i < len(t) && (t[i] >= 0x80 || ascii::isalnum(t[i]: rune));

// "[label](target)" starting at t[i] == '['. Gives the end of each part.
fn link_at(t: []u8, i: size) ((size, size) | void) = {
	let depth = 0z;
	let j = i;
	for (j < len(t); j += 1) {
		if (t[j] == '[') depth += 1
		else if (t[j] == ']') {
			depth -= 1;
			if (depth == 0) break;
		};
	};
	if (j + 1 >= len(t) || t[j + 1] != '(') return;
	let paren = 0z;
	for (let k = j + 1; k < len(t); k += 1) {
		if (t[k] == '(') paren += 1
		else if (t[k] == ')') {
			paren -= 1;
			if (paren == 0) return (j, k);
		};
	};
};

export fn inline(t: []u8, base: u8) []span = {
	let s = spans { out = [], cur = [], style = base };
	walk(&s, t, 0);
	cut(&s, 0);
	free(s.cur);
	return s.out;
};

fn walk(s: *spans, t: []u8, depth: size) void = {
	let i = 0z;
	for (i < len(t)) {
		const c = t[i];
		const rest = str_of(t[i..]);
		if (c == '\\' && i + 1 < len(t) && ascii::ispunct(t[i + 1]: rune)) {
			append(s.cur, t[i + 1])!;
			i += 2;
			continue;
		};
		if (c == '\n') {
			const st = s.style;
			cut(s, st);
			append(s.out, span { text = strings::dup("\n")!, style = 0 })!;
			i += 1;
			continue;
		};
		if (c == '`') {
			match (find(t, i + 1, "`")) {
			case let j: size =>
				const st = s.style;
				cut(s, st | CODE);
				append(s.cur, t[i + 1..j]...)!;
				cut(s, st);
				i = j + 1;
				continue;
			case void => void;
			};
		};
		const image = c == '!' && i + 1 < len(t) && t[i + 1] == '[';
		if ((c == '[' || image) && depth < 3) {
			const at = if (image) i + 1 else i;
			match (link_at(t, at)) {
			case let p: (size, size) =>
				const st = s.style;
				cut(s, st | (if (image) ITALIC else LINK));
				walk(s, t[at + 1..p.0], depth + 1);
				cut(s, st);
				i = p.1 + 1;
				continue;
			case void => void;
			};
		};
		if (c == '<') {
			match (find(t, i + 1, ">")) {
			case let j: size =>
				if (tag(s, str_of(t[i + 1..j]))) {
					i = j + 1;
					continue;
				};
			case void => void;
			};
		};
		if (c == '&' && entity(s, t, &i)) continue;
		let mark = "";
		let flag = 0u8;
		if (strings::hasprefix(rest, "**") || strings::hasprefix(rest, "__")) {
			mark = str_of(t[i..i + 2]);
			flag = BOLD;
		} else if (strings::hasprefix(rest, "~~")) {
			mark = "~~";
			flag = STRIKE;
		} else if (c == '*' || c == '_') {
			mark = str_of(t[i..i + 1]);
			flag = ITALIC;
		};
		if (flag != 0) {
			const n = len(mark);
			// snake_case is not emphasis
			const word = c == '_' && i > 0 && alnum_at(t, i - 1) && alnum_at(t, i + n);
			const open = s.style & flag == 0;
			const fits = if (open) {
				yield i + n < len(t) && t[i + n] != ' ' && find(t, i + n + 1, mark) is size;
			} else {
				yield i > 0 && t[i - 1] != ' ';
			};
			if (!word && fits) {
				cut(s, if (open) s.style | flag else s.style & ~flag);
				i += n;
				continue;
			};
			append(s.cur, t[i..i + n]...)!;
			i += n;
			continue;
		};
		append(s.cur, c)!;
		i += 1;
	};
};

// Returns false when "<...>" is ordinary text, like a generic in prose.
fn tag(s: *spans, inner: str) bool = {
	if (strings::hasprefix(inner, "http://") || strings::hasprefix(inner, "https://")) {
		const st = s.style;
		cut(s, st | LINK);
		append(s.cur, strings::toutf8(inner)...)!;
		cut(s, st);
		return true;
	};
	const closing = strings::hasprefix(inner, "/");
	const flag = switch (tag_name(inner)) {
	case "b", "strong" => yield BOLD;
	case "i", "em" => yield ITALIC;
	case "kbd", "code" => yield CODE;
	case "a" => yield LINK;
	case "s", "del" => yield STRIKE;
	case "sub", "sup", "span", "u" => yield 0u8;
	case "br" =>
		const st = s.style;
		cut(s, st);
		append(s.out, span { text = strings::dup("\n")!, style = 0 })!;
		return true;
	case => return false;
	};
	cut(s, if (closing) s.style & ~flag else s.style | flag);
	return true;
};

fn entity(s: *spans, t: []u8, i: *size) bool = {
	const rest = str_of(t[*i..]);
	const table: [_](str, str) = [
		("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
		("&nbsp;", " "), ("&mdash;", "—"), ("&copy;", "©"),
	];
	for (let e .. table) {
		if (strings::hasprefix(rest, e.0)) {
			append(s.cur, strings::toutf8(e.1)...)!;
			*i += len(e.0);
			return true;
		};
	};
	return false;
};
