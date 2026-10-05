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
	if (len(th.path) == 0) {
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