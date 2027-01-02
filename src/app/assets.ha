// Assets and resources: mascot, window icon, font lookup.

use fmt;
use os;
use strings;
use types::c;

// Directory of the executable including the trailing '/' ("./" if launched via PATH).
fn exe_dir() str = {
	const a = strings::toutf8(os::args[0]);
	let i = len(a);
	for (i > 0 && a[i - 1] != 47) {
		i -= 1;
	};
	if (i == 0) {
		return "./";
	};
	return strings::fromutf8(a[..i])!;
};

// Returns p if the file exists, otherwise frees p.
fn keep_if_exists(p: str) (str | void) = {
	if (os::exists(p)) {
		return p;
	};
	free(p);
	return void;
};

// Path to an asset (the string must be released with free).
fn find_asset(name: str) (str | void) = {
	match (keep_if_exists(fmt::asprintf("{}assets/{}", exe_dir(), name)!)) {
	case let p: str =>
		return p;
	case void => void;
	};
	// installed under any prefix: <prefix>/bin/leveret next to <prefix>/share/leveret
	match (keep_if_exists(fmt::asprintf("{}../share/leveret/assets/{}", exe_dir(), name)!)) {
	case let p: str =>
		return p;
	case void => void;
	};
	match (os::getenv("HOME")) {
	case let h: str =>
		match (keep_if_exists(fmt::asprintf("{}/.local/share/leveret/assets/{}", h, name)!)) {
		case let p: str =>
			return p;
		case void => void;
		};
	case void => void;
	};
	match (keep_if_exists(fmt::asprintf("/usr/share/leveret/assets/{}", name)!)) {
	case let p: str =>
		return p;
	case void => void;
	};
	return void;
};

// Loads a BMP asset into an SDL_Surface (null if the file is missing).
fn load_bmp(name: str) nullable *opaque = {
	let result: nullable *opaque = null;
	match (find_asset(name)) {
	case let p: str =>
		const cp = cstr(p);
		result = sdl_load_bmp(&cp[0]: *const c::char);
		free(cp);
		free(p);
	case void => void;
	};
	return result;
};

// Sets the window icon.
fn apply_icon(win: *opaque) void = {
	match (load_bmp("icon.bmp")) {
	case let s: *opaque =>
		sdl_set_window_icon(win, s);
		sdl_destroy_surface(s);
	case null => void;
	};
};

// The mascot as a texture.
fn load_mascot(ren: *opaque) nullable *opaque = {
	let tex: nullable *opaque = null;
	match (load_bmp("mascot.bmp")) {
	case let s: *opaque =>
		tex = sdl_create_texture_from_surface(ren, s);
		sdl_destroy_surface(s);
	case null => void;
	};
	return tex;
};

// The icon atlas (file and folder icons) as a texture.
fn load_icons(ren: *opaque) nullable *opaque = {
	let tex: nullable *opaque = null;
	match (load_bmp("icons.bmp")) {
	case let s: *opaque =>
		tex = sdl_create_texture_from_surface(ren, s);
		sdl_destroy_surface(s);
	case null => void;
	};
	return tex;
};

// Typical locations of monospace fonts (Arch/CachyOS, then Debian/Ubuntu).
const font_candidates: [_]str = [
	"/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf",
	"/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf",
	"/usr/share/fonts/TTF/CaskaydiaCoveNerdFont-Regular.ttf",
	"/usr/share/fonts/TTF/FiraCode-Regular.ttf",
	"/usr/share/fonts/TTF/DejaVuSansMono.ttf",
	"/usr/share/fonts/noto/NotoSansMono-Regular.ttf",
	"/usr/share/fonts/liberation/LiberationMono-Regular.ttf",
	"/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
	"/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
];

// Default font: LEVERET_FONT, the config file's font, then the first one found from the list.
fn find_font(configured: str) (str | void) = {
	match (os::getenv("LEVERET_FONT")) {
	case let f: str =>
		if (len(f) > 0 && os::exists(f)) {
			return f;
		};
	case void => void;
	};
	if (len(configured) > 0 && os::exists(configured)) {
		return configured;
	};
	for (let i = 0z; i < len(font_candidates); i += 1) {
		if (os::exists(font_candidates[i])) {
			return font_candidates[i];
		};
	};
	return void;
};

// Sans fonts for the retro look: DejaVu Sans is the closest common cousin of Verdana.
const ui_font_candidates: [_]str = [
	"/usr/share/fonts/TTF/DejaVuSans.ttf",
	"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
	"/usr/share/fonts/liberation/LiberationSans-Regular.ttf",
	"/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
	"/usr/share/fonts/noto/NotoSans-Regular.ttf",
];

fn find_ui_font() (str | void) = {
	for (let i = 0z; i < len(ui_font_candidates); i += 1) {
		if (os::exists(ui_font_candidates[i])) {
			return ui_font_candidates[i];
		};
	};
	return void;
};
