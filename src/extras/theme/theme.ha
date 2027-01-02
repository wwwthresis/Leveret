// theme: interface colors and picking up the dynamic Caelestia scheme.

use bytes;
use fmt;
use fs;
use io;
use os;
use sort;
use strings;

export type rgb = struct {
	r: u8,
	g: u8,
	b: u8,
};

export type theme = struct {
	// Window background, main text, accent (cursor, mascot) and selection.
	bg: rgb,
	fg: rgb,
	accent: rgb,
	selection: rgb,
	// Window background opacity 0..1. The blur behind the window is done by Hyprland itself.
	opacity: f32,
	// Syntax highlighting colors, indexed by syntax::kind (see palette()).
	syn: [12]rgb,
	// Path to scheme.json ("" means it could not be found, the theme stays default).
	path: str,
	// The last content read from scheme.json, used to notice changes.
	source: []u8,
	// Fixed Hearth palette: the Caelestia scheme is ignored.
	hearth: bool,
	// Old-desktop look: bevels, gradients, square corners, instant motion (`style = retro`).
	retro: bool,
	// Name of the chosen theme ("default" follows the system scheme).
	name: str,
	// A built-in or file theme is active: the Caelestia scheme is ignored.
	fixed: bool,
	// Theme file in use ("" for none) and what was last read from it, to notice edits.
	file: str,
	file_src: []u8,
};

def DEFAULT_OPACITY: f32 = 0.92;

// Creates a theme with the default colors.
export fn new() theme = {
	let th = theme {
		bg = rgb { r = 24, g = 26, b = 38 },
		fg = rgb { r = 220, g = 224, b = 240 },
		accent = rgb { r = 130, g = 170, b = 255 },
		selection = rgb { r = 60, g = 72, b = 112 },
		opacity = DEFAULT_OPACITY,
		syn = [rgb { r = 0, g = 0, b = 0 }...],
		path = "",
		source = [],
		hearth = false,
		retro = false,
		name = strings::dup("default")!,
		fixed = false,
		file = "",
		file_src = [],
	};
	match (os::getenv("LEVERET_OPACITY")) {
	case let s: str =>
		match (parse_percent(s)) {
		case let p: u32 =>
			th.opacity = (p: f32) / 100.0f32;
		case void => void;
		};
	case void => void;
	};
	th.path = scheme_path();
	palette(&th, []);
	return th;
};

export fn finish(th: *theme) void = {
	if (len(th.path) > 0) {
		free(th.path);
	};
	free(th.source);
	free(th.name);
	free(th.file);
	free(th.file_src);
};

// Checks whether the theme file or the Caelestia scheme has changed.
export fn poll(th: *theme) bool = {
	if (len(th.file) > 0) {
		const data = match (read_quiet(th.file)) {
		case let d: []u8 =>
			yield d;
		case void =>
			return false;
		};
		if (bytes::equal(data, th.file_src)) {
			free(data);
			return false;
		};
		free(th.file_src);
		th.file_src = data;
		return apply_text(th, data, true);
	};
	if (th.hearth || th.fixed || len(th.path) == 0) {
		return false;
	};
	const data = match (read_quiet(th.path)) {
	case let d: []u8 =>
		yield d;
	case void =>
		return false;
	};
	if (bytes::equal(data, th.source)) {
		free(data);
		return false;
	};
	free(th.source);
	th.source = data;
	return apply_scheme(th, data);
};

// Applies colors from the Caelestia scheme JSON.
export fn apply_scheme(th: *theme, src: []u8) bool = {
	const surface = color_or(src, "surface", color_or(src, "background", th.bg));
	const text = color_or(src, "onSurface", th.fg);
	const primary = color_or(src, "primary", th.accent);
	const container = color_or(src, "primaryContainer", th.selection);
	const found = has_key(src, "surface") || has_key(src, "background")
		|| has_key(src, "onSurface") || has_key(src, "primary");
	if (!found) {
		return false;
	};
	th.bg = surface;
	th.fg = text;
	th.accent = primary;
	th.selection = container;
	palette(th, src);
	return true;
};

// Hearth: warm dark brown, amber for focus, pine and cranberry in the code.
export fn use_hearth(th: *theme) void = {
	th.hearth = true;
	th.retro = false;
	th.bg = rgb { r = 30, g = 23, b = 20 };
	th.fg = rgb { r = 240, g = 228, b = 208 };
	th.accent = rgb { r = 237, g = 170, b = 72 };
	th.selection = rgb { r = 92, g = 58, b = 36 };
	const hex: [_]str = [
		"f0e4d0", "dc5a6e", "ecb04e", "f2d08c", "92c48a", "b9dba2",
		"e58b4c", "", "e8828d", "d2a679", "6fb09c", "e8c27c",
	];
	for (let i = 0z; i < len(hex); i += 1) {
		if (len(hex[i]) > 0) {
			th.syn[i] = parse_hex(strings::toutf8(hex[i])) as rgb;
		};
	};
	th.syn[0] = th.fg;
	th.syn[7] = mix(th.fg, th.bg, 48);
};

// Pulls a color toward cold blue-grey: what Hearth does to cards out of focus.
export fn frost(c: rgb, amount: u32) rgb = mix(c, rgb { r = 120, g = 150, b = 190 }, amount);

// ---- named themes ----

// Syntax kinds in the order of theme.syn, as they are spelled in theme files.
const kind_names: [_]str = [
	"plain", "keyword", "type", "function", "string", "escape",
	"number", "comment", "constant", "operator", "attribute", "key",
];

type builtin = struct {
	name: str,
	text: str,
};

// Themes shipped with the editor, written in the same format as user theme files.
// A theme without syntax lines gets the stock palette for its brightness.
const builtins: [_]builtin = [
	builtin { name = "light", text = `
bg = fafafa
fg = 202020
accent = 1e66f5
selection = cfdcf7
` },
	// Old-web and Windows 7 era: pale blue-grey chrome, link blue, Visual Studio 2010 code colors.
	builtin { name = "retro", text = `
style = retro
bg = f4f6f9
fg = 222222
accent = 4a76a8
selection = c9daee
syntax.keyword = 0000ff
syntax.type = 2b91af
syntax.function = 74531f
syntax.string = a31515
syntax.escape = ff0000
syntax.number = 1a6b3c
syntax.comment = 008000
syntax.constant = 2b91af
syntax.operator = 3b3b3b
syntax.attribute = 2b91af
syntax.key = 2b587a
` },
	builtin { name = "retro-dark", text = `
style = retro
bg = 1c2733
fg = d4dce6
accent = 5b9bd5
selection = 2f4a6b
syntax.keyword = 569cd6
syntax.type = 4ec9b0
syntax.function = dcdcaa
syntax.string = d69d85
syntax.escape = d7ba7d
syntax.number = b5cea8
syntax.comment = 6a9955
syntax.constant = 4fc1ff
syntax.operator = b4b4b4
syntax.attribute = 4ec9b0
syntax.key = 9cdcfe
` },
	builtin { name = "nord", text = `
bg = 2e3440
fg = d8dee9
accent = 88c0d0
selection = 434c5e
syntax.keyword = 81a1c1
syntax.type = 8fbcbb
syntax.function = 88c0d0
syntax.string = a3be8c
syntax.escape = ebcb8b
syntax.number = b48ead
syntax.comment = 616e88
syntax.constant = b48ead
syntax.operator = 81a1c1
syntax.attribute = d08770
syntax.key = 8fbcbb
` },
	builtin { name = "gruvbox", text = `
bg = 282828
fg = ebdbb2
accent = fabd2f
selection = 504945
syntax.keyword = fb4934
syntax.type = fabd2f
syntax.function = b8bb26
syntax.string = b8bb26
syntax.escape = fe8019
syntax.number = d3869b
syntax.comment = 928374
syntax.constant = d3869b
syntax.operator = 8ec07c
syntax.attribute = 83a598
syntax.key = 83a598
` },
	builtin { name = "solarized", text = `
bg = 002b36
fg = 93a1a1
accent = 268bd2
selection = 073642
syntax.keyword = 859900
syntax.type = b58900
syntax.function = 268bd2
syntax.string = 2aa198
syntax.escape = cb4b16
syntax.number = d33682
syntax.comment = 586e75
syntax.constant = 6c71c4
syntax.operator = 859900
syntax.attribute = cb4b16
syntax.key = 268bd2
` },
	builtin { name = "dracula", text = `
bg = 282a36
fg = f8f8f2
accent = bd93f9
selection = 44475a
syntax.keyword = ff79c6
syntax.type = 8be9fd
syntax.function = 50fa7b
syntax.string = f1fa8c
syntax.escape = ffb86c
syntax.number = bd93f9
syntax.comment = 6272a4
syntax.constant = bd93f9
syntax.operator = ff79c6
syntax.attribute = 50fa7b
syntax.key = 8be9fd
` },
];

// Colors back to the stock dark ones.
fn defaults(th: *theme) void = {
	th.bg = rgb { r = 24, g = 26, b = 38 };
	th.fg = rgb { r = 220, g = 224, b = 240 };
	th.accent = rgb { r = 130, g = 170, b = 255 };
	th.selection = rgb { r = 60, g = 72, b = 112 };
	th.hearth = false;
	th.retro = false;
	palette(th, []);
};

// The value of `key = value` in a theme text; lines starting with '#' are comments.
fn lookup(text: str, key: str) (str | void) = {
	let rest = text;
	for (len(rest) > 0) {
		const (head, tail) = strings::cut(rest, "\n");
		rest = tail;
		const line = strings::trim(head);
		if (len(line) == 0 || strings::hasprefix(line, "#")) {
			continue;
		};
		const (k, v) = strings::cut(line, "=");
		if (strings::trim(k) == key) {
			return strings::trim(v);
		};
	};
	return void;
};

fn lookup_color(text: str, key: str) (rgb | void) = {
	match (lookup(text, key)) {
	case let v: str =>
		return parse_hex(strings::toutf8(v));
	case void =>
		return void;
	};
};

// Colors from a theme text. `base = name` starts from another theme so a file lists
// only what it changes; a base can't have a base itself (no loops).
fn apply_text(th: *theme, src: []u8, allow_base: bool) bool = {
	const text = match (strings::fromutf8(src)) {
	case let s: str =>
		yield s;
	case =>
		return false;
	};
	let based = false;
	if (allow_base) {
		match (lookup(text, "base")) {
		case let b: str =>
			based = load_base(th, b);
		case void => void;
		};
	};
	if (!based) {
		defaults(th);
	};
	th.fixed = true;
	match (lookup(text, "style")) {
	case let v: str =>
		th.retro = v == "retro";
	case void => void;
	};
	let moved = false;
	match (lookup_color(text, "bg")) {
	case let c: rgb =>
		th.bg = c;
		moved = true;
	case void => void;
	};
	match (lookup_color(text, "fg")) {
	case let c: rgb =>
		th.fg = c;
		moved = true;
	case void => void;
	};
	match (lookup_color(text, "accent")) {
	case let c: rgb =>
		th.accent = c;
	case void => void;
	};
	match (lookup_color(text, "selection")) {
	case let c: rgb =>
		th.selection = c;
	case void => void;
	};
	// The stock palette depends on the background; a base keeps its own.
	if (moved && !based) {
		palette(th, []);
	} else if (moved) {
		th.syn[0] = th.fg;
		th.syn[7] = mix(th.fg, th.bg, 45);
	};
	for (let i = 0z; i < len(kind_names); i += 1) {
		const key = strings::concat("syntax.", kind_names[i])!;
		defer free(key);
		match (lookup_color(text, key)) {
		case let c: rgb =>
			th.syn[i] = c;
		case void => void;
		};
	};
	return true;
};

fn load_base(th: *theme, name: str) bool = {
	switch (name) {
	case "default", "dark" =>
		defaults(th);
		return true;
	case "hearth" =>
		use_hearth(th);
		return true;
	case => void;
	};
	for (let i = 0z; i < len(builtins); i += 1) {
		if (builtins[i].name == name) {
			return apply_text(th, strings::toutf8(builtins[i].text), false);
		};
	};
	return false;
};

fn theme_file(dir: str, name: str) str = {
	return strings::concat(dir, "/", name, ".theme")!;
};

// A plain file name keeps a theme name from walking out of the themes folder.
fn plain_name(name: str) bool = {
	return len(name) > 0 && !strings::contains(name, "/") && !strings::hasprefix(name, ".");
};

// Switches to a theme by name: "default" (follows the system scheme), a built-in one or
// `<dir>/<name>.theme`. Returns false and changes nothing when there is no such theme.
export fn select(th: *theme, name: str, dir: str) bool = {
	if (!plain_name(name)) {
		return false;
	};
	let ok = false;
	let file = "";
	if (name == "default") {
		defaults(th);
		th.fixed = false;
		// forget the last scheme so the next poll applies it again
		free(th.source);
		th.source = [];
		ok = true;
	} else if (load_base(th, name)) {
		th.fixed = true;
		ok = true;
	} else if (len(dir) > 0) {
		const path = theme_file(dir, name);
		match (read_quiet(path)) {
		case let d: []u8 =>
			ok = apply_text(th, d, true);
			if (ok) {
				free(th.file_src);
				th.file_src = d;
				file = path;
			} else {
				free(d);
				free(path);
			};
		case void =>
			free(path);
		};
	};
	if (!ok) {
		return false;
	};
	if (len(th.file) > 0) {
		free(th.file);
	};
	th.file = file;
	if (len(file) == 0) {
		free(th.file_src);
		th.file_src = [];
	};
	free(th.name);
	th.name = strings::dup(name)!;
	if (name == "default") {
		poll(th);
	};
	return true;
};

fn cmp_names(a: const *opaque, b: const *opaque) int = {
	const x = *(a: *str);
	const y = *(b: *str);
	return strings::compare(x, y);
};

// Names of all themes: "default", the built-in ones and the files in dir. The caller frees them.
export fn names(dir: str) []str = {
	let out: []str = [];
	append(out, strings::dup("default")!)!;
	append(out, strings::dup("hearth")!)!;
	for (let i = 0z; i < len(builtins); i += 1) {
		append(out, strings::dup(builtins[i].name)!)!;
	};
	if (len(dir) == 0) {
		return out;
	};
	const it = match (os::iter(dir)) {
	case let it: *fs::iterator =>
		yield it;
	case fs::error =>
		return out;
	};
	defer fs::finish(it);
	let mine: []str = [];
	defer free(mine);
	for (true) {
		const d = match (fs::next(it)) {
		case let d: fs::dirent =>
			yield d;
		case done =>
			break;
		case fs::error =>
			break;
		};
		if (!strings::hassuffix(d.name, ".theme")) {
			continue;
		};
		const raw = strings::toutf8(d.name);
		const base = strings::fromutf8_unsafe(raw[..len(raw) - 6]);
		if (!plain_name(base) || has_name(out, base)) {
			continue;
		};
		append(mine, strings::dup(base)!)!;
	};
	sort::sort(mine, size(str), &cmp_names)!;
	append(out, mine...)!;
	return out;
};

fn has_name(list: []str, name: str) bool = {
	for (let i = 0z; i < len(list); i += 1) {
		if (list[i] == name) {
			return true;
		};
	};
	return false;
};

// ---- parsing ----

// Path to the scheme: $XDG_STATE_HOME/caelestia/scheme.json or
// ~/.local/state/caelestia/scheme.json.
fn scheme_path() str = {
	match (os::getenv("XDG_STATE_HOME")) {
	case let s: str =>
		if (len(s) > 0) {
			return fmt::asprintf("{}/caelestia/scheme.json", s)!;
		};
	case void => void;
	};
	match (os::getenv("HOME")) {
	case let h: str =>
		if (len(h) > 0) {
			return fmt::asprintf("{}/.local/state/caelestia/scheme.json", h)!;
		};
	case void => void;
	};
	return "";
};

// Reads the whole file without error messages.
fn read_quiet(path: str) ([]u8 | void) = {
	const f = match (os::open(path)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return void;
	};
	defer io::close(f)!;
	const data = match (io::drain(f)) {
	case let d: []u8 =>
		yield d;
	case io::error =>
		return void;
	};
	return data;
};

// "85" -> 85. Digits only, at most 100.
fn parse_percent(s: str) (u32 | void) = {
	const b = strings::toutf8(s);
	if (len(b) == 0 || len(b) > 3) {
		return void;
	};
	let n = 0u32;
	for (let i = 0z; i < len(b); i += 1) {
		if (b[i] < 48 || b[i] > 57) {
			return void;
		};
		n = n * 10 + (b[i] - 48): u32;
	};
	if (n > 100) {
		return void;
	};
	return n;
};

// Value of a hexadecimal digit, or -1.
fn hexval(c: u8) i32 = {
	if (c >= 48 && c <= 57) {
		return (c - 48): i32;			// 0-9
	};
	if (c >= 97 && c <= 102) {
		return (c - 97): i32 + 10;		// a-f
	};
	if (c >= 65 && c <= 70) {
		return (c - 65): i32 + 10;		// A-F
	};
	return -1;
};

// Six hex digits (with or without a leading '#') -> color.
export fn parse_hex(s: []u8) (rgb | void) = {
	let i = 0z;
	if (len(s) > 0 && s[0] == 35) {
		i = 1;
	};
	if (len(s) < i + 6) {
		return void;
	};
	let v: [6]u8 = [0...];
	for (let k = 0z; k < 6; k += 1) {
		const d = hexval(s[i + k]);
		if (d < 0) {
			return void;
		};
		v[k] = d: u8;
	};
	return rgb {
		r = v[0] * 16 + v[1],
		g = v[2] * 16 + v[3],
		b = v[4] * 16 + v[5],
	};
};

fn is_space(c: u8) bool = c == 32 || c == 9 || c == 10 || c == 13;

// Looks in the JSON for a "key": "value" pair and returns the value (without quotes).
export fn json_string(src: []u8, key: str) ([]u8 | void) = {
	const k = strings::toutf8(key);
	for (let i = 0z; i + len(k) + 2 <= len(src); i += 1) {
		if (src[i] != 34) {
			continue;
		};
		if (!bytes::equal(src[i + 1..i + 1 + len(k)], k)) {
			continue;
		};
		let j = i + 1 + len(k);
		if (j >= len(src) || src[j] != 34) {
			continue;
		};
		j += 1;
		for (j < len(src) && is_space(src[j])) {
			j += 1;
		};
		if (j >= len(src) || src[j] != 58) {
			continue;
		};
		j += 1;
		for (j < len(src) && is_space(src[j])) {
			j += 1;
		};
		if (j >= len(src) || src[j] != 34) {
			continue;
		};
		j += 1;
		let e = j;
		for (e < len(src) && src[e] != 34) {
			e += 1;
		};
		return src[j..e];
	};
	return void;
};

fn has_key(src: []u8, key: str) bool = {
	match (json_string(src, key)) {
	case []u8 =>
		return true;
	case void =>
		return false;
	};
};

// The color for a key, or fallback if the key is missing or the value is not a color.
fn color_or(src: []u8, key: str, fallback: rgb) rgb = {
	let result = fallback;
	match (json_string(src, key)) {
	case let s: []u8 =>
		match (parse_hex(s)) {
		case let c: rgb =>
			result = c;
		case void => void;
		};
	case void => void;
	};
	return result;
};

// ---- tests: hare test theme ----

// A sample in the format written by caelestia-cli (json.dumps).
const sample: str = `{"name": "dynamic", "flavour": "default", "mode": "dark", "variant": "tonalspot", "colours": {"background": "131317", "surface": "131317", "onSurface": "e5e1e7", "primary": "bfc1ff", "primaryContainer": "6f72ac", "primaryFixed": "e0e0ff"}}`;

@test fn hex_parsing() void = {
	const c = parse_hex(strings::toutf8("bfc1ff")) as rgb;
	assert(c.r == 0xbf && c.g == 0xc1 && c.b == 0xff);
	const d = parse_hex(strings::toutf8("#00AaFf")) as rgb;
	assert(d.r == 0 && d.g == 0xaa && d.b == 0xff);
	assert(parse_hex(strings::toutf8("xyz123")) is void);
	assert(parse_hex(strings::toutf8("12")) is void);
};

@test fn json_lookup() void = {
	const src = strings::toutf8(sample);
	const p = json_string(src, "primary") as []u8;
	assert(bytes::equal(p, strings::toutf8("bfc1ff")));
	// A key with a common prefix is not confused: primaryContainer != primary.
	const pc = json_string(src, "primaryContainer") as []u8;
	assert(bytes::equal(pc, strings::toutf8("6f72ac")));
	assert(json_string(src, "nope") is void);
	// A value is not mistaken for a key.
	assert(json_string(src, "dark") is void);
};

@test fn scheme_applies() void = {
	let th = new();
	defer finish(&th);
	const before = th.fg;
	assert(apply_scheme(&th, strings::toutf8(sample)));
	assert(th.bg.r == 0x13 && th.bg.g == 0x13 && th.bg.b == 0x17);
	assert(th.fg.r == 0xe5 && th.fg.b == 0xe7);
	assert(th.accent.r == 0xbf && th.accent.g == 0xc1 && th.accent.b == 0xff);
	assert(th.selection.r == 0x6f);
	assert(th.fg.r != before.r);
	// Garbage or foreign JSON breaks nothing.
	const keep = th.accent;
	assert(!apply_scheme(&th, strings::toutf8("{\"x\": \"y\"}")));
	assert(th.accent.r == keep.r);
};

@test fn partial_scheme_keeps_defaults() void = {
	let th = new();
	defer finish(&th);
	const bg = th.bg;
	assert(apply_scheme(&th, strings::toutf8("{\"colours\": {\"primary\": \"ff0000\"}}")));
	assert(th.accent.r == 255 && th.accent.g == 0);
	assert(th.bg.r == bg.r);
};

@test fn percent_parsing() void = {
	assert(parse_percent("85") as u32 == 85);
	assert(parse_percent("100") as u32 == 100);
	assert(parse_percent("0") as u32 == 0);
	assert(parse_percent("101") is void);
	assert(parse_percent("") is void);
	assert(parse_percent("8x") is void);
};

// ---- syntax palette ----

// Defaults (Catppuccin-like): pastel on dark backgrounds, deeper on light ones.
const dark_hex: [_]str = [
	"cdd6f4", "cba6f7", "f9e2af", "89b4fa", "a6e3a1", "94e2d5",
	"fab387", "6c7086", "f5c2e7", "89dceb", "f2cdcd", "74c7ec",
];
const light_hex: [_]str = [
	"4c4f69", "8839ef", "df8e1d", "1e66f5", "40a02b", "179299",
	"fe640b", "9ca0b0", "ea76cb", "04a5e5", "e64553", "209fb5",
];
// Terminal colors of the scheme used for each kind (Caelestia writes term0..term15).
const term_keys: [_]str = [
	"", "term5", "term3", "term4", "term2", "term6",
	"term9", "", "term13", "term14", "term1", "term12",
];

fn luminance(c: rgb) u32 = {
	return ((c.r: u32) * 3 + (c.g: u32) * 6 + (c.b: u32)) / 10;
};

fn mix(a: rgb, b: rgb, t: u32) rgb = {
	// t in 0..100: share of b.
	return rgb {
		r = (((a.r: u32) * (100 - t) + (b.r: u32) * t) / 100): u8,
		g = (((a.g: u32) * (100 - t) + (b.g: u32) * t) / 100): u8,
		b = (((a.b: u32) * (100 - t) + (b.b: u32) * t) / 100): u8,
	};
};

// Recomputes the syntax palette for the current background. src is the scheme JSON (may be empty):
// its terminal colors win over the built-in defaults.
export fn palette(th: *theme, src: []u8) void = {
	const light = luminance(th.bg) > 140;
	for (let i = 0z; i < 12; i += 1) {
		let hex = dark_hex[i];
		if (light) {
			hex = light_hex[i];
		};
		let c = parse_hex(strings::toutf8(hex)) as rgb;
		if (len(term_keys[i]) > 0) {
			c = color_or(src, term_keys[i], c);
		};
		th.syn[i] = c;
	};
	th.syn[0] = th.fg;
	// Comments: the text color pulled toward the background, readable but quiet.
	th.syn[7] = mix(th.fg, th.bg, 45);
};

@test fn palette_follows_scheme() void = {
	let th = new();
	defer finish(&th);
	// Dark default.
	assert(th.syn[1].r == 0xcb);
	assert(apply_scheme(&th, strings::toutf8("{\"colours\": {\"surface\": \"101010\", \"onSurface\": \"eeeeee\", \"term5\": \"112233\"}}")));
	assert(th.syn[1].r == 0x11 && th.syn[1].g == 0x22);
	// Other kinds keep defaults.
	assert(th.syn[4].r == 0xa6);
	// Comments are between text and background.
	assert(th.syn[7].r > 0x10 && th.syn[7].r < 0xee);
	// A light background switches to the light palette.
	assert(apply_scheme(&th, strings::toutf8("{\"colours\": {\"surface\": \"fafafa\", \"onSurface\": \"202020\"}}")));
	assert(th.syn[1].r == 0x88);
};

@test fn hearth_is_warm_and_sticky() void = {
	let th = new();
	defer finish(&th);
	use_hearth(&th);
	assert(th.bg.r > th.bg.b);
	assert(th.accent.r > th.accent.b);
	// the scheme poll no longer touches it
	assert(!poll(&th));
	const f = frost(th.accent, 60);
	assert(f.b > th.accent.b && f.r < th.accent.r);
};

@test fn builtin_theme_applies() void = {
	let th = new();
	defer finish(&th);
	assert(select(&th, "nord", ""));
	assert(th.bg.r == 0x2e && th.accent.b == 0xd0);
	assert(th.syn[4].g == 0xbe);
	assert(th.name == "nord");
	// Plain text follows fg, the file didn't set it.
	assert(th.syn[0].r == th.fg.r);
	// Unknown names and paths leave it alone.
	assert(!select(&th, "nope", ""));
	assert(!select(&th, "../etc/passwd", ""));
	assert(th.name == "nord");
	// Light switches the stock palette.
	assert(select(&th, "light", ""));
	assert(th.syn[1].r == 0x88);
	// Back to the system scheme.
	assert(select(&th, "default", ""));
	assert(!th.fixed && th.name == "default");
};

@test fn theme_text_overrides_base() void = {
	let th = new();
	defer finish(&th);
	const src = "# mine\nbase = gruvbox\naccent = #ff0000\nsyntax.string = 00ff00\nbogus = 1\nfg = zzz\n";
	assert(apply_text(&th, strings::toutf8(src), true));
	assert(th.accent.r == 255 && th.accent.g == 0);
	assert(th.syn[4].g == 0xff);
	// The rest comes from the base; a bad color is ignored.
	assert(th.bg.r == 0x28 && th.fg.r == 0xeb);
	assert(th.syn[1].r == 0xfb);
	// A base that doesn't exist falls back to the stock colors.
	assert(apply_text(&th, strings::toutf8("base = nothing\nbg = 101010\n"), true));
	assert(th.bg.r == 0x10 && th.accent.r == 130);
};

@test fn theme_file_reloads() void = {
	const dir = os::tryenv("TMPDIR", "/tmp");
	const root = fmt::asprintf("{}/leveret-theme-test", dir)!;
	defer free(root);
	match (os::rmdirall(root)) {
	case => void;
	};
	assert(!(os::mkdir(root, 0o755) is fs::error));
	defer os::rmdirall(root)!;
	const path = fmt::asprintf("{}/mine.theme", root)!;
	defer free(path);
	const f = os::create(path, 0o644, fs::flag::WRONLY | fs::flag::TRUNC)!;
	io::write(f, strings::toutf8("base = nord\naccent = 112233\n"))!;
	io::close(f)!;

	let th = new();
	defer finish(&th);
	assert(select(&th, "mine", root));
	assert(th.accent.r == 0x11);
	assert(!poll(&th));
	const g = os::create(path, 0o644, fs::flag::WRONLY | fs::flag::TRUNC)!;
	io::write(g, strings::toutf8("base = nord\naccent = 445566\n"))!;
	io::close(g)!;
	assert(poll(&th));
	assert(th.accent.r == 0x44);

	const list = names(root);
	defer {
		for (let i = 0z; i < len(list); i += 1) {
			free(list[i]);
		};
		free(list);
	};
	assert(list[0] == "default");
	assert(has_name(list, "nord") && has_name(list, "mine"));
};

@test fn every_builtin_loads() void = {
	let th = new();
	defer finish(&th);
	for (let i = 0z; i < len(builtins); i += 1) {
		assert(select(&th, builtins[i].name, ""));
	};
	assert(select(&th, "retro", ""));
	assert(th.retro);
	assert(th.bg.r > 0xe0 && th.syn[1].b == 0xff);
	assert(select(&th, "retro-dark", ""));
	assert(th.bg.r < 0x40 && th.syn[7].g == 0x99);
	assert(th.retro);
	// the look follows the theme, and a theme based on retro keeps it
	assert(apply_text(&th, strings::toutf8("base = retro\naccent = ff0000\n"), true) && th.retro);
	assert(select(&th, "nord", "") && !th.retro);
};
