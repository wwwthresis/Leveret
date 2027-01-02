use os;
use types::c;

// Fonts that fill the gaps of the main one: CJK and symbols (Arch paths, then Debian). Emoji come
// from assets/emoji.ttf, because color emoji fonts are bitmaps that SDL_ttf cannot scale.
// Each line is one kind, and the first file of a kind that exists is taken.
const fallback_fonts: [_][]str = [
	[
		"/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
		"/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
		"/usr/share/fonts/wenquanyi/wqy-microhei/wqy-microhei.ttc",
		"/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
	],
	[
		"/usr/share/fonts/noto/NotoSansSymbols2-Regular.ttf",
		"/usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf",
	],
	[
		"/usr/share/fonts/TTF/DejaVuSans.ttf",
		"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
	],
];

// Set from the config file before the first font is opened; tried before the list.
let fallback_first = "";

// SDL_ttf does not own fallbacks, so they are remembered to be closed with their font.
type font_set = struct {
	font: *opaque,
	extra: []*opaque,
};

let font_sets: []font_set = [];

fn open_file(path: str, pt: f32) nullable *opaque = {
	const p = cstr(path);
	defer free(p);
	return ttf_open_font(&p[0]: *const c::char, pt);
};

// False when there is no such file or it does not load.
fn add_fallback(set: *font_set, path: str, pt: f32) bool = {
	if (len(path) == 0 || !os::exists(path)) {
		return false;
	};
	match (open_file(path, pt)) {
	case let f: *opaque =>
		if (!ttf_add_fallback_font(set.font, f)) {
			ttf_close_font(f);
			return false;
		};
		append(set.extra, f)!;
		return true;
	case null =>
		return false;
	};
};

fn open_font(path: str, pt: f32) nullable *opaque = {
	const font = match (open_file(path, pt)) {
	case let f: *opaque =>
		yield f;
	case null =>
		return null;
	};
	let set = font_set { font = font, extra = [] };
	add_fallback(&set, fallback_first, pt);
	match (find_asset("emoji.ttf")) {
	case let p: str =>
		add_fallback(&set, p, pt);
		free(p);
	case void => void;
	};
	for (let kind .. fallback_fonts) {
		for (let p .. kind) {
			if (add_fallback(&set, p, pt)) {
				break;
			};
		};
	};
	append(font_sets, set)!;
	return font;
};

fn close_font(font: *opaque) void = {
	for (let i = 0z; i < len(font_sets); i += 1) {
		if (font_sets[i].font != font) {
			continue;
		};
		ttf_clear_fallback_fonts(font);
		for (let f .. font_sets[i].extra) {
			ttf_close_font(f);
		};
		free(font_sets[i].extra);
		delete(font_sets[i]);
		break;
	};
	ttf_close_font(font);
};
