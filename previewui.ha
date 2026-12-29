// The preview pane: lays the blocks of preview/ out into boxes of text, then draws and scrolls them.

use anim;
use buffer;
use editor;
use fs;
use os;
use paths;
use preview;
use strings;
use syntax;
use theme;
use types::c;

@symbol("TTF_SetFontStyle") fn ttf_set_font_style(font: *opaque, style: u32) void;
@symbol("SDL_IOFromConstMem") fn sdl_io_from_const_mem(mem: *opaque, size_: size) nullable *opaque;
@symbol("IMG_Load_IO") fn img_load_io(src: *opaque, closeio: bool) nullable *surface;
@symbol("IMG_LoadSizedSVG_IO") fn img_load_sized_svg(src: *opaque, w: int, h: int) nullable *surface;

// size classes of the preview fonts
def PF_BODY: u8 = 0;
def PF_MONO: u8 = 5;
def PF_CLASSES: size = 6;
const PF_SCALE: [PF_CLASSES]f32 = [1.05, 1.9, 1.5, 1.25, 1.1, 1.0];
def PF_BOLD: u8 = 1;
def PF_ITALIC: u8 = 2;

// Prose reads better proportional; the editor font is used when none of these exist.
// Order: regular, bold, italic, bold italic.
const sans_fonts: [_][4]str = [
	["/usr/share/fonts/noto/NotoSans-Regular.ttf", "/usr/share/fonts/noto/NotoSans-Bold.ttf",
		"/usr/share/fonts/noto/NotoSans-Italic.ttf", "/usr/share/fonts/noto/NotoSans-BoldItalic.ttf"],
	["/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf", "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
		"/usr/share/fonts/truetype/noto/NotoSans-Italic.ttf", "/usr/share/fonts/truetype/noto/NotoSans-BoldItalic.ttf"],
	["/usr/share/fonts/TTF/DejaVuSans.ttf", "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
		"/usr/share/fonts/TTF/DejaVuSans-Oblique.ttf", "/usr/share/fonts/TTF/DejaVuSans-BoldOblique.ttf"],
	["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
		"/usr/share/fonts/truetype/dejavu/DejaVuSans-Oblique.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-BoldOblique.ttf"],
];

// color roles, resolved while drawing so a theme change needs no new layout
def PC_FG: u8 = 0;
def PC_DIM: u8 = 1;
def PC_ACCENT: u8 = 2;
def PC_BLOCK: u8 = 3;
def PC_LINE: u8 = 4;
def PC_SYN: u8 = 16; // + syntax::kind

def PI_TEXT: u8 = 0;
def PI_RECT: u8 = 1;
def PI_IMAGE: u8 = 2;

type pitem = struct {
	what: u8,
	color: u8,
	face: u8,
	// relative to the top left of the page
	x: f32,
	y: f32,
	w: f32,
	h: f32,
	// source line, to follow the editor
	line: size,
	text: str,
	tex: nullable *opaque,
};

// One per side of the split.
type pvpane = struct {
	on: bool,
	items: []pitem,
	height: f32,
	// what the layout was made from
	built: bool,
	path: str,
	serial: u64,
	length: size,
	width: f32,
	pt: f32,
	scroll: f32,
	target: f32,
	// cursor line of the editor beside it, last time it was followed
	follow: size,
	// area of the last frame
	ax: f32,
	ay: f32,
	aw: f32,
	ah: f32,
};

type pvfonts = struct {
	faces: [PF_CLASSES * 4]nullable *opaque,
	pt: f32,
};

fn pv_new() pvpane = pvpane {
	on = false, items = [], height = 0.0, built = false, path = strings::dup("")!, serial = 0,
	length = 0, width = 0.0, pt = 0.0, scroll = 0.0, target = 0.0, follow = 0,
	ax = 0.0, ay = 0.0, aw = 0.0, ah = 0.0,
};

fn pv_clear(p: *pvpane) void = {
	for (let it .. p.items) {
		match (it.tex) {
		case let t: *opaque => sdl_destroy_texture(t);
		case null => void;
		};
		free(it.text);
	};
	delete(p.items[..]);
	p.height = 0.0;
	p.built = false;
};

fn pv_finish(a: *app) void = {
	for (let i = 0z; i < len(a.pv); i += 1) {
		pv_clear(&a.pv[i]);
		free(a.pv[i].items);
		free(a.pv[i].path);
	};
	pv_close_fonts(&a.pvf);
};

fn pv_close_fonts(f: *pvfonts) void = {
	for (let i = 0z; i < len(f.faces); i += 1) {
		match (f.faces[i]) {
		case let font: *opaque => close_font(font);
		case null => void;
		};
		f.faces[i] = null;
	};
};

fn pv_face(a: *app, id: u8) *opaque = {
	match (a.pvf.faces[id]) {
	case let f: *opaque => return f;
	case null => void;
	};
	const cls = id / 4;
	const style = id % 4;
	const pt = a.pvf.pt * PF_SCALE[cls];
	if (cls != PF_MONO) {
		for (let set .. sans_fonts) {
			if (!os::exists(set[style])) continue;
			match (open_font(set[style], pt)) {
			case let f: *opaque =>
				a.pvf.faces[id] = f;
				return f;
			case null => void;
			};
		};
	};
	match (open_font(a.fontpath, pt)) {
	case let f: *opaque =>
		ttf_set_font_style(f, style: u32);
		a.pvf.faces[id] = f;
		return f;
	case null =>
		return a.efont;
	};
};

// whole pixels, or text goes blurry; layout values are never negative
fn whole(v: f32) f32 = (v: int): f32;

// ---- panes ----

fn pv_side(a: *app) size = if (split_live(a) && a.right) 1z else 0z;

fn pv_shows(a: *app, side: size, d: *doc) bool =
	a.pv[side].on && d.pic == null && preview::kind_of(d.path) != preview::kind::NONE;

// The pane with the focus shows a preview: there is no text to type into.
fn previewing(a: *app) bool = !a.gv.active && pv_shows(a, pv_side(a), cur(a));

fn pv_toggle(a: *app) void = {
	const p = &a.pv[pv_side(a)];
	if (a.gv.active) return;
	if (cur(a).pic != null || preview::kind_of(cur(a).path) == preview::kind::NONE) {
		say(a, "Preview works for Markdown, CSV, JSON and SVG files");
		return;
	};
	p.on = !p.on;
	if (p.on) {
		pv_clear(p);
		p.scroll = 0.0;
		p.target = 0.0;
		p.follow = 0;
		lsp_comp_close(a);
		lsp_hover_clear(a);
		git_peek_close(a);
		ui_close_find(&a.u);
	};
};

// Editor on the left, the same file rendered on the right.
fn pv_beside(a: *app) void = {
	if (a.gv.active) return;
	if (cur(a).pic != null || preview::kind_of(cur(a).path) == preview::kind::NONE) {
		say(a, "Preview works for Markdown, CSV, JSON and SVG files");
		return;
	};
	if (!split_live(a)) {
		split_toggle(a);
	};
	if (!a.right) {
		swap_panes(a);
	};
	// now on the right: turn it into the preview and give the focus back to the text
	a.pv[1].on = false;
	a.pv[0].on = false;
	pv_toggle(a);
	swap_panes(a);
};

// ---- layout ----

type flow = struct {
	a: *app,
	p: *pvpane,
	y: f32,
	// body line height
	em: f32,
	s: f32,
	line: size,
};

fn measure(font: *opaque, s: []u8) f32 = text_width(font, s);

fn add_item(f: *flow, it: pitem) size = {
	append(f.p.items, it)!;
	return len(f.p.items) - 1;
};

fn add_rect(f: *flow, x: f32, y: f32, w: f32, h: f32, color: u8) size = add_item(f, pitem {
	what = PI_RECT, color = color, face = 0, x = x, y = y, w = w, h = h, line = f.line,
	text = "", tex = null,
});

fn add_word(f: *flow, x: f32, y: f32, w: f32, h: f32, s: []u8, face: u8, color: u8) void = {
	add_item(f, pitem {
		what = PI_TEXT, color = color, face = face, x = x, y = y, w = w, h = h, line = f.line,
		text = strings::dup(strings::fromutf8_unsafe(s))!, tex = null,
	});
};

// One visual line being filled: pieces of the same style are merged so each needs one texture.
type piece = struct {
	text: []u8,
	style: u8,
	face: u8,
	color: u8,
	x: f32,
	w: f32,
};

type linebuf = struct {
	pieces: []piece,
	w: f32,
};

fn line_add(lb: *linebuf, font: *opaque, word: []u8, style: u8, face: u8, color: u8) void = {
	if (len(lb.pieces) > 0) {
		const last = &lb.pieces[len(lb.pieces) - 1];
		if (last.style == style && last.face == face && last.color == color) {
			append(last.text, word...)!;
			const w = measure(font, last.text);
			lb.w += w - last.w;
			last.w = w;
			return;
		};
	};
	let text: []u8 = [];
	append(text, word...)!;
	const w = measure(font, word);
	append(lb.pieces, piece { text = text, style = style, face = face, color = color, x = lb.w, w = w })!;
	lb.w += w;
};

fn line_emit(f: *flow, lb: *linebuf, x: f32, width: f32, lh: f32, centered: bool) void = {
	const shift = if (centered && lb.w < width) (width - lb.w) / 2.0f32 else 0.0f32;
	const s = f.s;
	for (let p .. lb.pieces) {
		const px = x + shift + p.x;
		if (p.style & preview::CODE != 0) {
			add_rect(f, px - 2.0f32 * s, f.y + lh * 0.08f32, p.w + 4.0f32 * s, lh * 0.84f32, PC_BLOCK);
		};
		add_word(f, px, f.y, p.w, lh, p.text, p.face, p.color);
		if (p.style & preview::LINK != 0) {
			add_rect(f, px, f.y + lh * 0.86f32, p.w, whole(1.0f32 * s), PC_ACCENT);
		};
		if (p.style & preview::STRIKE != 0) {
			add_rect(f, px, f.y + lh * 0.52f32, p.w, whole(1.0f32 * s), p.color);
		};
		free(p.text);
	};
	delete(lb.pieces[..]);
	lb.w = 0.0;
	f.y += lh;
};

// Wrapping measures a word again for every line it breaks into, so an endless one (base64,
// minified text) is cut, like the editor cuts very long lines.
def PV_LONG: size = 2000;

fn head_of(s: []u8) []u8 = {
	if (len(s) <= PV_LONG) return s;
	let n = PV_LONG;
	for (n > 0 && s[n] & 0xC0 == 0x80) n -= 1;
	return s[..n];
};

// Bytes of s that fit into width, at least one character.
fn fit_bytes(font: *opaque, s: []u8, width: f32) size = {
	let lo = 1z;
	for (lo < len(s) && s[lo] & 0xC0 == 0x80) lo += 1;
	let n = lo;
	let step = lo;
	for (step < len(s)) {
		step += 1;
		for (step < len(s) && s[step] & 0xC0 == 0x80) step += 1;
		if (measure(font, s[..step]) > width) break;
		n = step;
	};
	return n;
};

// Wraps spans into the column. face_base picks the size, extra forces a style (bold headings).
fn flow_spans(
	f: *flow,
	spans: []preview::span,
	x: f32,
	width: f32,
	cls: u8,
	extra: u8,
	color: u8,
	centered: bool,
) void = {
	let lb = linebuf { pieces = [], w = 0.0 };
	defer free(lb.pieces);
	const base = pv_face(f.a, cls * 4 + extra);
	const lh = (ttf_get_font_line_skip(base): f32) * 1.18f32;
	const start = f.y;
	for (let sp .. spans) {
		if (sp.text == "\n") {
			line_emit(f, &lb, x, width, lh, centered);
			continue;
		};
		const mono = sp.style & preview::CODE != 0;
		let st = extra;
		if (sp.style & preview::BOLD != 0) st |= PF_BOLD;
		if (sp.style & preview::ITALIC != 0) st |= PF_ITALIC;
		const face = (if (mono) PF_MONO else cls) * 4 + st;
		const col = if (sp.style & preview::LINK != 0) PC_ACCENT else color;
		const font = pv_face(f.a, face);
		const b = strings::toutf8(sp.text);
		let i = 0z;
		for (i < len(b)) {
			// a word with the spaces after it
			let j = i;
			for (j < len(b) && b[j] != ' ') j += 1;
			const end = j;
			for (j < len(b) && b[j] == ' ') j += 1;
			let word = head_of(b[i..j]);
			const solid = if (end - i < len(word)) end - i else len(word);
			i = j;
			const ww = measure(font, word[..solid]);
			if (lb.w + ww > width && lb.w > 0.0f32) {
				line_emit(f, &lb, x, width, lh, centered);
			};
			// no room even on an empty line: cut it
			for (len(word) > 1) {
				const n = fit_bytes(font, word, width);
				if (n >= len(word)) break;
				line_add(&lb, font, word[..n], sp.style, face, col);
				line_emit(f, &lb, x, width, lh, centered);
				word = word[n..];
			};
			// a space never starts a line
			if (lb.w == 0.0f32 && len(word) > 0 && word[0] == ' ') continue;
			line_add(&lb, font, word, sp.style, face, col);
		};
	};
	if (len(lb.pieces) > 0 || f.y == start) {
		line_emit(f, &lb, x, width, lh, centered);
	};
};

// Names used after ``` that are not file extensions.
fn fence_ext(lang: str) str = switch (lang) {
case "rust" => yield "rs";
case "python" => yield "py";
case "shell", "bash", "fish", "zsh", "console" => yield "sh";
case "javascript", "jsx" => yield "js";
case "typescript", "tsx" => yield "ts";
case "hare" => yield "ha";
case "golang" => yield "go";
case "c++" => yield "cpp";
case "markdown" => yield "md";
case => yield lang;
};

fn lay_code(f: *flow, text: str, lang: str, x: f32, width: f32) void = {
	const s = f.s;
	const pad = 12.0f32 * s;
	const face = PF_MONO * 4;
	const font = pv_face(f.a, face);
	const lh = (ttf_get_font_line_skip(font): f32) * 1.08f32;
	const top = f.y;
	const bg = add_rect(f, x, top, width, 0.0, PC_BLOCK);
	f.y += pad;

	const fake = strings::concat("x.", fence_ext(lang))!;
	defer free(fake);
	const hl = syntax::detect(fake);
	let st = syntax::NORMAL;
	let spans: []syntax::span = [];
	defer free(spans);
	let row: []u8 = [];
	defer free(row);

	const src = strings::toutf8(text);
	let at = 0z;
	for (at <= len(src)) {
		let end = at;
		for (end < len(src) && src[end] != '\n') end += 1;
		delete(row[..]);
		for (let c .. src[at..end]) {
			if (c == '\t') {
				append(row, [' ', ' ', ' ', ' ']...)!;
			} else if (c != '\r') {
				append(row, c)!;
			};
		};
		at = end + 1;
		if (len(row) > PV_LONG) {
			const keep = len(head_of(row));
			delete(row[keep..]);
			append(row, strings::toutf8("…")...)!;
		};

		delete(spans[..]);
		st = syntax::highlight_line(hl, st, row, &spans);
		let px = x + pad;
		let pos = 0z;
		let k = 0z;
		const limit = x + width - pad;
		for (pos < len(row)) {
			// the next run of one color: a span, or the plain text before it
			for (k < len(spans) && spans[k].end <= pos) k += 1;
			let stop = len(row);
			let color = PC_FG;
			if (k < len(spans)) {
				if (spans[k].start > pos) {
					stop = spans[k].start;
				} else {
					stop = spans[k].end;
					color = PC_SYN + (spans[k].kind: u8);
				};
			};
			let part = row[pos..stop];
			const n = fit_bytes(font, part, limit - px);
			const w = measure(font, part[..n]);
			// not even one character fits here
			if (w > limit - px && px > x + pad) {
				px = x + pad;
				f.y += lh;
				continue;
			};
			part = part[..n];
			stop = pos + n;
			add_word(f, px, f.y, w, lh, part, face, color);
			px += w;
			pos = stop;
		};
		f.y += lh;
	};
	f.y += pad;
	f.p.items[bg].h = f.y - top;
};

fn cell_width(f: *flow, cell: []preview::span, bold: u8) f32 = {
	let w = 0.0f32;
	for (let sp .. cell) {
		if (sp.text == "\n") continue;
		const cls = if (sp.style & preview::CODE != 0) PF_MONO else PF_BODY;
		w += measure(pv_face(f.a, cls * 4 + bold), strings::toutf8(sp.text));
	};
	return w;
};

fn lay_table(f: *flow, rows: []preview::block, x: f32, width: f32) void = {
	const s = f.s;
	const pad = 10.0f32 * s;
	let ncols = 0z;
	for (let r .. rows) if (len(r.cells) > ncols) ncols = len(r.cells);
	if (ncols == 0) return;

	let cols: []f32 = alloc([0.0f32...], ncols)!;
	defer free(cols);
	for (let r .. rows) {
		const bold = if (r.head) PF_BOLD else 0u8;
		for (let i = 0z; i < len(r.cells); i += 1) {
			const w = cell_width(f, r.cells[i], bold) + 2.0f32 * pad + 2.0f32 * s;
			if (w > cols[i]) cols[i] = w;
		};
	};
	// narrow columns keep their width, the wide ones share what is left
	let total = 0.0f32;
	for (let w .. cols) total += w;
	if (total > width) {
		const fair = width / (ncols: f32);
		let small = 0.0f32;
		let big = 0.0f32;
		for (let w .. cols) {
			if (w <= fair) small += w
			else big += w;
		};
		for (let i = 0z; i < ncols; i += 1) {
			if (cols[i] > fair) cols[i] = cols[i] / big * (width - small);
		};
		total = width;
	};

	const hair = whole(1.0f32 * s);
	add_rect(f, x, f.y, total, hair, PC_LINE);
	for (let r .. rows) {
		f.line = r.line;
		const top = f.y;
		let bg = 0z;
		if (r.head) bg = add_rect(f, x, top, total, 0.0, PC_BLOCK) + 1;
		let bottom = top + f.em;
		let cx = x;
		for (let i = 0z; i < ncols; i += 1) {
			if (i < len(r.cells)) {
				f.y = top + 5.0f32 * s;
				flow_spans(f, r.cells[i], cx + pad, cols[i] - 2.0f32 * pad, PF_BODY,
					if (r.head) PF_BOLD else 0u8, PC_FG, false);
				if (f.y + 5.0f32 * s > bottom) bottom = f.y + 5.0f32 * s;
			};
			cx += cols[i];
		};
		if (bg > 0) f.p.items[bg - 1].h = bottom - top;
		f.y = bottom;
		add_rect(f, x, f.y, total, hair, PC_LINE);
	};
};

// A texture for a picture file or SVG source, with its natural size.
fn load_picture(a: *app, src: []u8, is_svg: bool, max_w: f32) ((*opaque, f32, f32) | void) = {
	if (len(src) == 0) return;
	const io = match (sdl_io_from_const_mem(&src[0]: *opaque, len(src))) {
	case let p: *opaque => yield p;
	case null => return;
	};
	let surf = match (img_load_io(io, true)) {
	case let p: *surface => yield p;
	case null => return;
	};
	const w = surf.w: f32;
	const h = surf.h: f32;
	if (w < 1.0f32 || h < 1.0f32) {
		sdl_destroy_surface(surf);
		return;
	};
	// a small icon is drawn again, sharp, instead of being stretched
	if (is_svg && w < 256.0f32 * a.scale && h < 256.0f32 * a.scale) {
		const k = 256.0f32 * a.scale / (if (w > h) w else h);
		match (sdl_io_from_const_mem(&src[0]: *opaque, len(src))) {
		case let again: *opaque =>
			match (img_load_sized_svg(again, (w * k): int, (h * k): int)) {
			case let big: *surface =>
				sdl_destroy_surface(surf);
				surf = big;
			case null => void;
			};
			// this one does not close the stream itself
			sdl_close_io(again);
		case null => void;
		};
	};
	defer sdl_destroy_surface(surf);
	match (sdl_create_texture_from_surface(a.ren, surf)) {
	case let t: *opaque =>
		return (t, surf.w: f32, surf.h: f32);
	case null => void;
	};
};

def PICTURE_LIMIT: size = 16 * 1024 * 1024;

fn read_picture(dir: str, src: str) ([]u8 | void) = {
	const full = paths::resolve(dir, src);
	defer free(full);
	const st = match (os::stat(full)) {
	case let st: fs::filestat => yield st;
	case fs::error => return;
	};
	// a device or a pipe named by a document would hang the editor
	if (!fs::isfile(st.mode) || st.sz > PICTURE_LIMIT) return;
	return read_file(full);
};

fn lay_picture(f: *flow, tex: *opaque, w: f32, h: f32, x: f32, width: f32, centered: bool) void = {
	let dw = w;
	let dh = h;
	if (dw > width) {
		dh = h * width / w;
		dw = width;
	};
	const dx = if (centered) x + (width - dw) / 2.0f32 else x;
	add_item(f, pitem {
		what = PI_IMAGE, color = 0, face = 0, x = dx, y = f.y, w = dw, h = dh, line = f.line,
		text = "", tex = tex,
	});
	f.y += dh;
};

// Lays the whole document out into a column `width` wide.
fn pv_build(a: *app, p: *pvpane, d: *doc, width: f32) void = {
	pv_clear(p);
	const s = a.scale;
	const body = pv_face(a, PF_BODY * 4);
	let f = flow {
		a = a, p = p, y = 24.0f32 * s, em = ttf_get_font_line_skip(body): f32, s = s, line = 0,
	};
	const src = buffer::to_bytes(&d.ed.buf);
	defer free(src);
	const k = preview::kind_of(d.path);
	if (k == preview::kind::SVG) {
		match (load_picture(a, src, true, width)) {
		case let t: (*opaque, f32, f32) =>
			lay_picture(&f, t.0, t.1, t.2, 0.0, width, true);
		case void =>
			const msg = [preview::span { text = "This is not a picture SDL_image can read.", style = 0 }];
			flow_spans(&f, msg, 0.0, width, PF_BODY, 0, PC_DIM, false);
		};
		p.height = f.y + 24.0f32 * s;
		return;
	};

	const blocks = preview::parse(k, src);
	defer preview::finish(blocks);
	const dir = paths::dirname(d.path);
	const gap = f.em * 0.6f32;
	const hair = whole(1.0f32 * s);
	for (let i = 0z; i < len(blocks); i += 1) {
		const b = &blocks[i];
		f.line = b.line;
		switch (b.kind) {
		case preview::bkind::HEADING =>
			const level = if (b.level > 4) 4u8 else b.level;
			if (i > 0) f.y += f.em * 0.5f32;
			flow_spans(&f, b.spans, 0.0, width, level, PF_BOLD, PC_FG, b.centered);
			if (level <= 2) {
				f.y += 4.0f32 * s;
				add_rect(&f, 0.0, f.y, width, hair, PC_LINE);
			};
			f.y += gap;
		case preview::bkind::PARA =>
			flow_spans(&f, b.spans, 0.0, width, PF_BODY, 0, PC_FG, b.centered);
			f.y += gap;
		case preview::bkind::ITEM =>
			const indent = ((b.level: f32) + 1.0f32) * f.em * 1.3f32;
			const font = pv_face(a, PF_BODY * 4);
			const mb = strings::toutf8(b.marker);
			const mw = measure(font, mb);
			add_word(&f, indent - mw - f.em * 0.4f32, f.y, mw,
				(ttf_get_font_line_skip(font): f32) * 1.18f32, mb, PF_BODY * 4, PC_ACCENT);
			flow_spans(&f, b.spans, indent, width - indent, PF_BODY, 0, PC_FG, false);
			const more = i + 1 < len(blocks) && blocks[i + 1].kind == preview::bkind::ITEM;
			f.y += if (more) 2.0f32 * s else gap;
		case preview::bkind::QUOTE =>
			const indent = (b.level: f32) * f.em;
			const top = f.y;
			flow_spans(&f, b.spans, indent, width - indent, PF_BODY, 0, PC_DIM, false);
			for (let q = 0u8; q < b.level; q += 1) {
				add_rect(&f, (q: f32) * f.em + 2.0f32 * s, top, 3.0f32 * s, f.y - top, PC_ACCENT);
			};
			f.y += gap;
		case preview::bkind::CODEBLOCK =>
			lay_code(&f, b.text, b.lang, 0.0, width);
			f.y += gap;
		case preview::bkind::RULE =>
			f.y += gap;
			add_rect(&f, 0.0, f.y, width, 2.0f32 * hair, PC_LINE);
			f.y += gap * 2.0f32;
		case preview::bkind::ROW =>
			let j = i + 1;
			for (j < len(blocks) && blocks[j].kind == preview::bkind::ROW && !blocks[j].head) j += 1;
			lay_table(&f, blocks[i..j], 0.0, width);
			f.y += gap;
			i = j - 1;
		case preview::bkind::IMAGE =>
			let shown = false;
			match (read_picture(dir, b.text)) {
			case let data: []u8 =>
				defer free(data);
				const is_svg = preview::kind_of(b.text) == preview::kind::SVG;
				match (load_picture(a, data, is_svg, width)) {
				case let t: (*opaque, f32, f32) =>
					let w = t.1 * s;
					if (b.width > 0) w = (b.width: f32) * s;
					lay_picture(&f, t.0, w, t.2 * w / t.1, 0.0, width, b.centered);
					shown = true;
				case void => void;
				};
			case void => void;
			};
			if (!shown) {
				flow_spans(&f, b.spans, 0.0, width, PF_BODY, 0, PC_DIM, b.centered);
			};
			f.y += gap;
		};
	};
	p.height = f.y + 48.0f32 * s;
};

// ---- frame ----

fn pv_color(th: *theme::theme, role: u8) theme::rgb = switch (role) {
case PC_DIM => yield mix(th.fg, th.bg, 0.3f32);
case PC_ACCENT => yield th.accent;
case =>
	yield if (role > PC_SYN && role - PC_SYN < 12) th.syn[(role - PC_SYN): size] else th.fg;
};

// Brings the block made from source line `line` into view.
fn pv_reveal(p: *pvpane, line: size) void = {
	let at = 0.0f32;
	for (let it .. p.items) {
		if (it.line > line) break;
		at = it.y;
	};
	if (at < p.target + p.ah * 0.1f32 || at > p.target + p.ah * 0.8f32) {
		p.target = at - p.ah * 0.35f32;
	};
};

fn pv_limit(p: *pvpane) void = {
	const max = p.height - p.ah;
	if (p.target > max) p.target = max;
	if (p.target < 0.0f32) p.target = 0.0;
};

fn pv_frame(a: *app, side: size, cv: *canvas, d: *doc, dt: f32) pace = {
	const p = &a.pv[side];
	const s = cv.scale;
	p.ax = cv.ox;
	p.ay = cv.oy;
	p.aw = cv.w;
	p.ah = cv.h;

	const pt = a.ed_pt * a.scale;
	if (pt != a.pvf.pt) {
		pv_close_fonts(&a.pvf);
		a.pvf.pt = pt;
		for (let i = 0z; i < len(a.pv); i += 1) a.pv[i].built = false;
	};
	let width = cv.w - 64.0f32 * s;
	const wide = pt * 48.0f32;
	if (width > wide && preview::kind_of(d.path) == preview::kind::MARKDOWN) width = wide;
	if (width < 80.0f32 * s) width = 80.0f32 * s;

	const same = p.built && p.path == d.path && p.width == width && p.pt == pt;
	const changed = p.serial != d.ed.last.serial || p.length != d.ed.buf.length;
	let wake = 0u32;
	// while someone is typing next to it, wait for a pause
	if (same && changed && sdl_get_ticks() - a.last_input < 150) {
		wake = 160;
	} else if (!same || changed) {
		if (p.path != d.path) {
			p.scroll = 0.0;
			p.target = 0.0;
		};
		set_str(&p.path, d.path);
		pv_build(a, p, d, width);
		p.built = true;
		p.serial = d.ed.last.serial;
		p.length = d.ed.buf.length;
		p.width = width;
		p.pt = pt;
	};

	// follow the cursor of the same file in the other pane
	if (split_live(a) && side != pv_side(a) && &a.docs[a.active] == d) {
		const line = buffer::line_of(&d.ed.buf, d.ed.cur);
		if (line != p.follow) {
			p.follow = line;
			pv_reveal(p, line);
		};
	};
	pv_limit(p);
	p.scroll = anim::approach(p.scroll, p.target, 16.0f32, dt, 0.5f32);

	const clip = irect { x = cv.ox: int, y = cv.oy: int, w = cv.w: int, h = cv.h: int };
	sdl_set_render_clip_rect(a.ren, &clip);
	const x0 = whole(cv.ox + (cv.w - width) / 2.0f32);
	const y0 = whole(cv.oy) - whole(p.scroll);
	for (let i = 0z; i < len(p.items); i += 1) {
		const it = &p.items[i];
		const y = y0 + whole(it.y);
		if (y + it.h < cv.oy || y > cv.oy + cv.h) continue;
		const x = x0 + whole(it.x);
		switch (it.what) {
		case PI_RECT =>
			// tints go over the window color, which may itself be translucent
			if (it.color == PC_BLOCK || it.color == PC_LINE) {
				fill(a.ren, x, y, it.w, it.h, a.th.fg, if (it.color == PC_BLOCK) 0.08f32 else 0.18f32);
			} else {
				fill(a.ren, x, y, it.w, it.h, pv_color(&a.th, it.color), 1.0f32);
			};
		case PI_IMAGE =>
			match (it.tex) {
			case let t: *opaque =>
				const dst = frect { x = x, y = y, w = it.w, h = it.h };
				sdl_render_texture(a.ren, t, null, &dst);
			case null => void;
			};
		case =>
			pv_draw_word(a, it, x, y);
		};
	};
	// scroll position
	if (p.height > cv.h) {
		let th = cv.h * cv.h / p.height;
		if (th < 24.0f32 * s) th = 24.0f32 * s;
		const ty = cv.oy + (cv.h - th) * p.scroll / (p.height - cv.h);
		fill(a.ren, cv.ox + cv.w - 6.0f32 * s, ty, 4.0f32 * s, th, a.th.fg, 0.25f32);
	};
	sdl_set_render_clip_rect(a.ren, null);
	return pace { animating = p.scroll != p.target, wake_ms = wake };
};

// Textures are made the first time a word comes on screen.
fn pv_draw_word(a: *app, it: *pitem, x: f32, y: f32) void = {
	if (it.tex == null) {
		const b = strings::toutf8(it.text);
		if (len(b) == 0) return;
		const white = color { r = 255, g = 255, b = 255, a = 255 };
		match (ttf_render_text_blended(pv_face(a, it.face), &b[0]: *const c::char, len(b), white)) {
		case let surf: *opaque =>
			it.tex = sdl_create_texture_from_surface(a.ren, surf);
			sdl_destroy_surface(surf);
		case null => return;
		};
	};
	match (it.tex) {
	case let t: *opaque =>
		let w = 0.0f32;
		let h = 0.0f32;
		sdl_get_texture_size(t, &w, &h);
		const col = pv_color(&a.th, it.color);
		sdl_set_texture_color_mod(t, col.r, col.g, col.b);
		const dst = frect { x = x, y = y + whole((it.h - h) / 2.0f32), w = w, h = h };
		sdl_render_texture(a.ren, t, null, &dst);
	case null => void;
	};
};

// ---- input ----

// The pane under x when it shows a preview.
fn pv_at(a: *app, x: f32) (size | void) = {
	if (a.gv.active) return;
	const other = in_other_pane(a, x);
	const side = if (other) 1z - pv_side(a) else pv_side(a);
	const d = if (other) &a.docs[a.other] else cur(a);
	if (pv_shows(a, side, d)) return side;
};

fn pv_wheel(a: *app, x: f32, dy: f32) bool = {
	match (pv_at(a, x)) {
	case let side: size =>
		const p = &a.pv[side];
		p.target -= dy * 72.0f32 * a.scale;
		pv_limit(p);
		return true;
	case void =>
		return false;
	};
};

// Scrolling keys of a focused preview. Returns whether the key was used.
fn pv_key(a: *app, k: key_event) bool = {
	if (k.mods & KMOD_CTRL != 0) return false;
	const p = &a.pv[pv_side(a)];
	const line = 48.0f32 * a.scale;
	if (k.key == SDLK_UP) {
		p.target -= line;
	} else if (k.key == SDLK_DOWN) {
		p.target += line;
	} else if (k.key == SDLK_PAGEUP) {
		p.target -= p.ah * 0.9f32;
	} else if (k.key == SDLK_PAGEDOWN || k.key == SDLK_SPACE) {
		p.target += p.ah * 0.9f32;
	} else if (k.key == SDLK_HOME) {
		p.target = 0.0;
	} else if (k.key == SDLK_END) {
		p.target = p.height;
	} else if (k.key == SDLK_ESCAPE) {
		p.on = false;
	} else {
		return false;
	};
	pv_limit(p);
	return true;
};

// Double click goes to the source of what was clicked.
fn pv_click(a: *app, y: f32, clicks: u8) void = {
	if (clicks < 2) return;
	const p = &a.pv[pv_side(a)];
	const at = y - p.ay + p.scroll;
	let line = 0z;
	for (let it .. p.items) {
		if (it.y > at) break;
		line = it.line;
	};
	const ed = &cur(a).ed;
	p.on = false;
	if (line < buffer::line_count(&ed.buf)) {
		editor::set_cursor(ed, buffer::line_start(&ed.buf, line), false);
	};
};

// The Preview / Edit button in the corner of each pane that can have one.
fn pv_chip_w(a: *app, cv: *canvas) f32 = text_w(&a.u, cv, "Preview") + 20.0f32 * cv.scale;

fn pv_chip(a: *app, cv: *canvas, th: *theme::theme, side: size, d: *doc, pane: canvas) void = {
	if (d.pic != null || preview::kind_of(d.path) == preview::kind::NONE) return;
	const u = &a.u;
	const s = cv.scale;
	const on = a.pv[side].on;
	const label = if (on) "Edit" else "Preview";
	const w = pv_chip_w(a, cv);
	const h = cv.lh + 6.0f32 * s;
	const bars = if (on) 8.0f32 * s else bars_w(if (side == pv_side(a)) &a.v else &a.v2, &pane);
	const x = pane.ox + pane.w - bars - w - 10.0f32 * s;
	const y = pane.oy + 8.0f32 * s;
	const hot = over(u, x, y, w, h);
	rrect(u, cv.ren, x, y, w, h, 6.0f32 * s, panel_color(th, if (hot) 0.22f32 else 0.12f32), 0.95f32);
	draw_text(u, cv, label, x + (w - text_w(u, cv, label)) / 2.0f32, y + 3.0f32 * s, th.fg, 0.9f32);
	add_hit(u, action::PREVIEW_CHIP, side, x, y, w, h);
};

fn pv_draw_chips(a: *app, cv: *canvas, th: *theme::theme) void = {
	if (a.gv.active || a.u.menu != action::NONE || ui_modal(&a.u) || a.u.find) return;
	if (split_live(a)) {
		const mine = pv_side(a);
		pv_chip(a, cv, th, mine, cur(a), a.ecv);
		pv_chip(a, cv, th, 1 - mine, &a.docs[a.other], pane_canvas(a, !a.right));
	} else {
		pv_chip(a, cv, th, 0, cur(a), a.ecv);
	};
};

fn pv_chip_pick(a: *app, side: size) void = {
	if (side != pv_side(a) && split_live(a)) {
		swap_panes(a);
	};
	pv_toggle(a);
};
