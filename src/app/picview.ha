// Image tabs: the picture is shown in the editor area instead of text.

use ascii;
use fmt;
use fs;
use math;
use os;
use paths;
use strings;
use types::c;

// The front of SDL_Surface, enough to read the size.
type surface = struct {
	flags: u32,
	format: u32,
	w: int,
	h: int,
};

@symbol("IMG_Load") fn img_load(file: *const c::char) nullable *surface;
@symbol("SDL_ScaleSurface") fn sdl_scale_surface(surf: *surface, w: int, h: int, mode: int) nullable *surface;
@symbol("SDL_SetTextureScaleMode") fn sdl_set_texture_scale_mode(tex: *opaque, mode: int) bool;

// Larger pictures are shrunk for the GPU; the size on screen still follows the original.
def MAX_SIDE: int = 8192;
def PIC_ZOOM_MIN: f32 = 0.02f32;
def PIC_ZOOM_MAX: f32 = 64.0f32;

type picview = struct {
	path: str,
	tex: nullable *opaque,
	failed: bool,
	// Size of the file's picture and of the file itself.
	w: int,
	h: int,
	bytes: size,
	// Zoom to the window, or a fixed zoom (screen pixels per picture pixel).
	fit: bool,
	zoom: f32,
	// The picture point shown in the middle of the area.
	cx: f32,
	cy: f32,
	// What was drawn last, for the wheel and the drag.
	shown_zoom: f32,
	drag: bool,
	lx: f32,
	ly: f32,
};

fn is_image(path: str) bool = {
	const ext = ascii::strlower(paths::extension(path))!;
	defer free(ext);
	switch (ext) {
	case "png", "jpg", "jpeg", "gif", "bmp", "webp", "qoi", "tga", "ico" =>
		return true;
	case =>
		return false;
	};
};

fn pic_new(path: str) *picview = {
	const pv = alloc(picview {
		path = strings::dup(path)!,
		tex = null,
		failed = false,
		w = 0,
		h = 0,
		bytes = 0,
		fit = true,
		zoom = 1.0f32,
		cx = 0.0f32,
		cy = 0.0f32,
		shown_zoom = 1.0f32,
		drag = false,
		lx = 0.0f32,
		ly = 0.0f32,
	})!;
	return pv;
};

fn pic_unload(pv: *picview) void = {
	match (pv.tex) {
	case let t: *opaque =>
		sdl_destroy_texture(t);
	case null => void;
	};
	pv.tex = null;
	pv.failed = false;
};

fn pic_free(pv: *picview) void = {
	pic_unload(pv);
	free(pv.path);
	free(pv);
};

// Decodes the file into a texture. Done when the tab is first drawn, because that is when
// there is a renderer; stb inside SDL_image takes a few ms for an ordinary photo.
fn pic_load(pv: *picview, ren: *opaque) void = {
	match (os::stat(pv.path)) {
	case let st: fs::filestat =>
		pv.bytes = st.sz;
	case => void;
	};
	const cs = c::fromstr(pv.path)!;
	defer free(cs);
	let surf = match (img_load(cs)) {
	case let s: *surface => yield s;
	case null =>
		pv.failed = true;
		return;
	};
	pv.w = surf.w;
	pv.h = surf.h;
	const big = if (surf.w > surf.h) surf.w else surf.h;
	if (big > MAX_SIDE) {
		const k = MAX_SIDE: f32 / big: f32;
		match (sdl_scale_surface(surf, (surf.w: f32 * k): int, (surf.h: f32 * k): int, 1)) {
		case let s: *surface =>
			sdl_destroy_surface(surf);
			surf = s;
		case null => void;
		};
	};
	match (sdl_create_texture_from_surface(ren, surf)) {
	case let t: *opaque =>
		pv.tex = t;
	case null =>
		pv.failed = true;
	};
	sdl_destroy_surface(surf);
};

fn kind_of(path: str) str = {
	const ext = ascii::strupper(paths::extension(path))!;
	defer free(ext);
	// the caller frees the result, so literals must be copied too
	return strings::dup(if (ext == "JPG") "JPEG" else ext)!;
};

fn human_size(n: size) str = {
	if (n >= 1048576) {
		return fmt::asprintf("{}.{} MB", n / 1048576, (n % 1048576) * 10 / 1048576)!;
	};
	if (n >= 1024) {
		return fmt::asprintf("{} KB", n / 1024)!;
	};
	return fmt::asprintf("{} B", n)!;
};

// Zoom that shows the whole picture in the area (never above 100%).
fn fit_zoom(pv: *picview, cv: *canvas) f32 = {
	const m = 24.0f32 * cv.scale;
	const zx = (cv.w - 2.0f32 * m) / pv.w: f32;
	const zy = (cv.h - 2.0f32 * m - 28.0f32 * cv.scale) / pv.h: f32;
	const z = if (zx < zy) zx else zy;
	return if (z > 1.0f32) 1.0f32 else if (z < PIC_ZOOM_MIN) PIC_ZOOM_MIN else z;
};

// Draws the tab. Returns true while it still needs frames (nothing here animates).
fn pic_draw(a: *app, pv: *picview) void = {
	const cv = &a.ecv;
	const th = &a.th;
	const ren = cv.ren;
	const s = cv.scale;
	fill(ren, cv.ox, cv.oy, cv.w, cv.h, th.bg, 1.0f32);
	if (pv.tex == null && !pv.failed) {
		pic_load(pv, ren);
	};
	const dim = mix(th.fg, th.bg, 0.45f32);
	const tex = match (pv.tex) {
	case let t: *opaque => yield t;
	case null =>
		const msg = "This picture could not be opened";
		const tw = text_w(&a.u, cv, msg);
		draw_text(&a.u, cv, msg, cv.ox + (cv.w - tw) / 2.0f32, cv.oy + cv.h / 2.0f32, dim, 1.0f32);
		return;
	};
	const z = if (pv.fit) fit_zoom(pv, cv) else pv.zoom;
	pv.shown_zoom = z;
	if (pv.fit) {
		pv.cx = pv.w: f32 / 2.0f32;
		pv.cy = pv.h: f32 / 2.0f32;
	};
	const dw = pv.w: f32 * z;
	const dh = pv.h: f32 * z;
	const mid_x = cv.ox + cv.w / 2.0f32;
	const mid_y = cv.oy + (cv.h - 28.0f32 * s) / 2.0f32;
	const dx = mid_x - pv.cx * z;
	const dy = mid_y - pv.cy * z;

	// squares behind the picture for transparent pixels
	const clip = irect {
		x = cv.ox: int,
		y = cv.oy: int,
		w = cv.w: int,
		h = (cv.h - 28.0f32 * s): int,
	};
	sdl_set_render_clip_rect(ren, &clip);
	const x0 = if (dx > cv.ox) dx else cv.ox;
	const y0 = if (dy > cv.oy) dy else cv.oy;
	const x1 = if (dx + dw < cv.ox + cv.w) dx + dw else cv.ox + cv.w;
	const y1 = if (dy + dh < cv.oy + cv.h) dy + dh else cv.oy + cv.h;
	const q = 12.0f32 * s;
	if (x1 > x0 && y1 > y0) {
		fill(ren, x0, y0, x1 - x0, y1 - y0, th.fg, 0.07f32);
		let row = 0z;
		for (let yy = y0; yy < y1; yy += q) {
			let col = row % 2;
			for (let xx = x0 + (col: f32) * q; xx < x1; xx += 2.0f32 * q) {
				const w = if (xx + q > x1) x1 - xx else q;
				const h = if (yy + q > y1) y1 - yy else q;
				fill(ren, xx, yy, w, h, th.fg, 0.07f32);
			};
			row += 1;
		};
	};
	// smooth when shrinking, hard pixels when zoomed in
	sdl_set_texture_scale_mode(tex, if (z >= 2.0f32) 0 else 1);
	const dst = frect { x = dx, y = dy, w = dw, h = dh };
	sdl_render_texture(ren, tex, null, &dst);
	sdl_set_render_clip_rect(ren, null);

	// info strip
	const bar_y = cv.oy + cv.h - 28.0f32 * s;
	fill(ren, cv.ox, bar_y, cv.w, 28.0f32 * s, panel_color(th, 0.06f32), 1.0f32);
	fill(ren, cv.ox, bar_y, cv.w, 1.0f32, th.fg, 0.1f32);
	const kind = kind_of(pv.path);
	defer free(kind);
	const weight = human_size(pv.bytes);
	defer free(weight);
	const pct = (z * 100.0f32 + 0.5f32): int;
	const info = fmt::asprintf("{}   {} × {}   {}   {}   {}%{}",
		paths::basename(pv.path), pv.w, pv.h, kind, weight, pct, if (pv.fit) " (fit)" else "")!;
	defer free(info);
	draw_text(&a.u, cv, info, cv.ox + 12.0f32 * s, bar_y + (28.0f32 * s - cv.lh) / 2.0f32, dim, 1.0f32);
	const hint = "wheel zoom   drag move   0 fit   1 100%";
	const hw = text_w(&a.u, cv, hint);
	if (hw + 24.0f32 * s + text_w(&a.u, cv, info) < cv.w) {
		draw_text(&a.u, cv, hint, cv.ox + cv.w - hw - 12.0f32 * s, bar_y + (28.0f32 * s - cv.lh) / 2.0f32, dim, 0.7f32);
	};
};

// Takes over from "fit" so the zoom can change by hand.
fn pic_free_zoom(pv: *picview) void = {
	if (pv.fit) {
		pv.fit = false;
		pv.zoom = pv.shown_zoom;
	};
};

fn pic_zoom_at(a: *app, pv: *picview, factor: f32, x: f32, y: f32) void = {
	pic_free_zoom(pv);
	const cv = &a.ecv;
	const mid_x = cv.ox + cv.w / 2.0f32;
	const mid_y = cv.oy + (cv.h - 28.0f32 * cv.scale) / 2.0f32;
	// the picture point under (x, y) must stay under it
	const px = pv.cx + (x - mid_x) / pv.zoom;
	const py = pv.cy + (y - mid_y) / pv.zoom;
	let z = pv.zoom * factor;
	z = if (z < PIC_ZOOM_MIN) PIC_ZOOM_MIN else if (z > PIC_ZOOM_MAX) PIC_ZOOM_MAX else z;
	pv.zoom = z;
	pv.cx = px - (x - mid_x) / z;
	pv.cy = py - (y - mid_y) / z;
};

fn pic_wheel(a: *app, pv: *picview, dy: f32) void = {
	const f = math::powf64(1.18f64, dy: f64): f32;
	pic_zoom_at(a, pv, f, a.u.mx, a.u.my);
};

fn pic_down(pv: *picview, x: f32, y: f32, clicks: u8) void = {
	if (clicks >= 2) {
		// double click flips between fit and the real size
		if (pv.fit) {
			pv.fit = false;
			pv.zoom = 1.0f32;
		} else {
			pv.fit = true;
		};
		return;
	};
	pv.drag = true;
	pv.lx = x;
	pv.ly = y;
};

fn pic_move(pv: *picview, x: f32, y: f32) void = {
	if (!pv.drag) {
		return;
	};
	pic_free_zoom(pv);
	pv.cx -= (x - pv.lx) / pv.zoom;
	pv.cy -= (y - pv.ly) / pv.zoom;
	pv.lx = x;
	pv.ly = y;
};

// Keys of an image tab. Returns whether the key was used.
fn pic_key(a: *app, pv: *picview, k: key_event) bool = {
	if ((k.mods & KMOD_CTRL) != 0) {
		return false;
	};
	const cv = &a.ecv;
	const mx = cv.ox + cv.w / 2.0f32;
	const my = cv.oy + (cv.h - 28.0f32 * cv.scale) / 2.0f32;
	if (k.key == SDLK_0 || k.key == SDLK_HOME) {
		pv.fit = true;
	} else if (k.key == SDLK_1) {
		pic_free_zoom(pv);
		pv.zoom = 1.0f32;
	} else if (k.key == SDLK_EQUALS || k.key == 0x2B) {
		pic_zoom_at(a, pv, 1.25f32, mx, my);
	} else if (k.key == SDLK_MINUS) {
		pic_zoom_at(a, pv, 0.8f32, mx, my);
	} else {
		return false;
	};
	return true;
};
