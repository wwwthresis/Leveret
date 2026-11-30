// theme: interface colors and picking up the dynamic Caelestia scheme.

use bytes;
use fmt;
use fs;
use io;
use os;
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
};

// Checks whether the Caelestia scheme has changed.
export fn poll(th: *theme) bool = {
	if (th.hearth || len(th.path) == 0) {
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
