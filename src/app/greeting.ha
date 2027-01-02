// Greeting: a display-font welcome with a scene that fits the season and the hour.

use anim;
use math;
use mood;
use strings;
use theme;
use types::c;

type glyph = struct {
	tex: nullable *opaque,
	w: f32,
	h: f32,
};

type greet = struct {
	font: nullable *opaque,
	glyphs: []glyph,
	// Natural size of the whole title line.
	title_w: f32,
	title_h: f32,
	subtitle: str,
	scene: mood::scene,
	winter: bool,
	born: u64,
	// Set when the user starts working: the greeting fades out from then.
	gone_at: u64,
	// Stay until the first keystroke instead of fading after a few seconds
	// (an empty untitled document has nothing else to show).
	sticky: bool,
};

def SHOW_MS: u64 = 3600;
def FADE_MS: u64 = 700;
// the letters have landed by then, what moves afterwards is slow
def ENTRANCE_MS: u64 = 2500;
def DRIFT_MS: u32 = 33;

fn greet_new(ren: *opaque, fontpath: str, pt: f32, w: mood::when, name: str, sticky: bool) greet = {
	const g = mood::greet(w, name);
	defer mood::greeting_finish(&g);
	let gr = greet {
		font = open_font(fontpath, pt),
		glyphs = [],
		title_w = 0.0,
		title_h = 0.0,
		subtitle = strings::dup(g.subtitle)!,
		scene = g.scene,
		winter = mood::winter(w),
		born = sdl_get_ticks(),
		gone_at = 0,
		sticky = sticky,
	};
	const font = match (gr.font) {
	case let f: *opaque =>
		yield f;
	case null =>
		return gr;
	};
	const white = color { r = 255, g = 255, b = 255, a = 255 };
	// one texture per letter so each can arrive on its own
	let it = strings::iter(g.title);
	for (true) {
		const r = match (strings::next(&it)) {
		case let r: rune =>
			yield r;
		case done =>
			break;
		};
		const s = strings::fromrunes([r])!;
		defer free(s);
		const b = strings::toutf8(s);
		let gl = glyph { tex = null, w = 0.0, h = 0.0 };
		match (ttf_render_text_blended(font, &b[0]: *const c::char, len(b), white)) {
		case let surf: *opaque =>
			gl.tex = sdl_create_texture_from_surface(ren, surf);
			sdl_destroy_surface(surf);
		case null => void;
		};
		match (gl.tex) {
		case let t: *opaque =>
			sdl_get_texture_size(t, &gl.w, &gl.h);
		case null => void;
		};
		gr.title_w += gl.w;
		if (gl.h > gr.title_h) {
			gr.title_h = gl.h;
		};
		append(gr.glyphs, gl)!;
	};
	return gr;
};

fn greet_finish(g: *greet) void = {
	for (let i = 0z; i < len(g.glyphs); i += 1) {
		match (g.glyphs[i].tex) {
		case let t: *opaque =>
			sdl_destroy_texture(t);
		case null => void;
		};
	};
	free(g.glyphs);
	free(g.subtitle);
	match (g.font) {
	case let f: *opaque =>
		close_font(f);
	case null => void;
	};
};

// Call when the user starts typing, clicking or opens something.
fn greet_dismiss(g: *greet) void = {
	if (g.gone_at == 0) {
		g.gone_at = sdl_get_ticks();
	};
};

// 0 once it is over, 1 while fully shown.
fn greet_alpha(g: *greet, now: u64) f32 = {
	if (g.gone_at != 0) {
		const t = (now - g.gone_at: u64): f32 / (FADE_MS: f32);
		return 1.0f32 - anim::clamp01(t);
	};
	if (g.sticky) {
		return 1.0f32;
	};
	const age = now - g.born;
	if (age < SHOW_MS) {
		return 1.0f32;
	};
	return 1.0f32 - anim::clamp01(((age - SHOW_MS): f32) / (FADE_MS: f32));
};

fn greet_visible(g: *greet, now: u64) bool = greet_alpha(g, now) > 0.0f32;

fn fract(x: f64) f32 = (x - math::floorf64(x)): f32;

// Cheap stable pseudo-random value in 0..1 for particle i and channel ch.
fn noise(i: size, ch: size) f32 = {
	const v = (i: f64) * 12.9898 + (ch: f64) * 78.233;
	return fract(math::sinf64(v) * 43758.5453);
};

fn disc(u: *ui, ren: *opaque, x: f32, y: f32, r: f32, col: theme::rgb, a: f32) void = {
	rrect(u, ren, x - r, y - r, r * 2.0f32, r * 2.0f32, r, col, a);
};

// A soft round glow made of a few stacked discs.
fn glow(u: *ui, ren: *opaque, x: f32, y: f32, r: f32, col: theme::rgb, a: f32) void = {
	for (let k = 0z; k < 16; k += 1) {
		const f = 1.0f32 - (k: f32) * 0.06f32;
		disc(u, ren, x, y, r * f, col, a * 0.022f32);
	};
};

// Draws the greeting inside the editor area of cv. Returns how soon it wants the next
// frame: 1 at once, 0 never. Left alone for a while, the scene holds still.
fn greet_draw(g: *greet, u: *ui, cv: *canvas, th: *theme::theme, idle: u64) u32 = {
	const now = sdl_get_ticks();
	const fade = greet_alpha(g, now);
	if (fade <= 0.0f32) {
		return 0;
	};
	const age = now - g.born;
	const rested = if (idle > anim::REST_AFTER) idle - anim::REST_AFTER else 0u64;
	const still = g.gone_at == 0 && g.sticky && rested > 0;
	const t = ((if (rested < age) age - rested else 0u64): f32) / 1000.0f32;
	const s = cv.scale;
	const ren = cv.ren;

	scene_draw(g, u, cv, th, t, fade);

	// Title: letters rise and fade in one after another, then a warm shimmer runs along them.
	let k = 1.0f32;
	if (g.title_w > cv.w * 0.88f32) {
		k = cv.w * 0.88f32 / g.title_w;
	};
	const tw = g.title_w * k;
	let x = cv.ox + (cv.w - tw) / 2.0f32;
	const base_y = cv.oy + cv.h * 0.2f32 - g.title_h * k / 2.0f32;
	const base = if (g.winter) mix(th.fg, th.accent, 0.12f32) else th.fg;
	for (let i = 0z; i < len(g.glyphs); i += 1) {
		const gl = g.glyphs[i];
		const start = 0.25f32 + (i: f32) * 0.05f32;
		const p = anim::ease_out(anim::clamp01((t - start) / 0.55f32));
		const sweep = x - cv.ox - cv.w / 2.0f32;
		// shimmer: a bump travelling left to right every few seconds
		const pos = fract((t * 0.25f32: f64)): f32 * 3.0f32 - 1.0f32;
		const rel = (sweep / cv.w) - (pos - 0.5f32);
		const bump = math::expf64((-(rel * rel * 60.0f32): f64)): f32;
		const shimmer = if (t > 1.6f32) bump else 0.0f32;
		const col = mix(base, th.accent, 0.15f32 + 0.85f32 * shimmer);
		match (gl.tex) {
		case let tex: *opaque =>
			sdl_set_texture_color_mod(tex, col.r, col.g, col.b);
			sdl_set_texture_alpha_mod(tex, (p * fade * 255.0f32): u8);
			const dst = frect {
				x = x,
				y = base_y + (1.0f32 - p) * 18.0f32 * s,
				w = gl.w * k,
				h = gl.h * k,
			};
			sdl_render_texture(ren, tex, null, &dst);
		case null => void;
		};
		x += gl.w * k;
	};

	// A thin rule under the title and the subtitle, arriving after the letters.
	const settled = 0.25f32 + (len(g.glyphs): f32) * 0.05f32 + 0.3f32;
	const sp = anim::ease_out(anim::clamp01((t - settled) / 0.8f32));
	const ry = base_y + g.title_h * k + 12.0f32 * s;
	const rw = tw * 0.5f32 * sp;
	fill(ren, cv.ox + (cv.w - rw) / 2.0f32, ry, rw, 1.5f32 * s, th.accent, 0.7f32 * fade);
	const dim = mix(th.fg, th.bg, 0.22f32);
	const sw = text_w(u, cv, g.subtitle);
	draw_text(u, cv, g.subtitle, cv.ox + (cv.w - sw) / 2.0f32, ry + 14.0f32 * s, dim, sp * fade);
	if (still) return 0;
	return if (age < ENTRANCE_MS || fade < 1.0f32) 1 else DRIFT_MS;
};

// The effect behind the words.
fn scene_draw(g: *greet, u: *ui, cv: *canvas, th: *theme::theme, t: f32, fade: f32) void = {
	const s = cv.scale;
	const ren = cv.ren;
	const x0 = cv.ox;
	const y0 = cv.oy;
	const w = cv.w;
	const h = cv.h;
	const snow = theme::rgb { r = 235, g = 242, b = 255 };
	switch (g.scene) {
	case mood::scene::SNOW =>
		for (let i = 0z; i < 90; i += 1) {
			const speed = 0.04f32 + noise(i, 1) * 0.07f32;
			const yy = fract(((t * speed + noise(i, 2)): f64)) * (h + 20.0f32 * s) - 10.0f32 * s;
			const xx = noise(i, 0) * w + math::sinf64((t * 0.7f32 + noise(i, 3) * 6.28f32): f64): f32 * 18.0f32 * s;
			const r = (1.2f32 + noise(i, 4) * 2.6f32) * s;
			// the near flakes are bigger and brighter
			disc(u, ren, x0 + xx, y0 + yy, r, snow, (0.25f32 + 0.15f32 * r / s) * fade);
		};
		if (g.winter) {
			// a faint warm glow from below, like a window light on the snow
			glow(u, ren, x0 + w / 2.0f32, y0 + h * 1.02f32, h * 0.55f32, th.accent, 0.7f32 * fade);
		};
	case mood::scene::SUNRISE =>
		const rise = anim::ease_out(anim::clamp01(t / 2.4f32));
		glow(u, ren, x0 + w / 2.0f32, y0 + h * (1.15f32 - 0.35f32 * rise), h * 0.62f32, th.accent, fade);
	case mood::scene::MOTES =>
		for (let i = 0z; i < 40; i += 1) {
			const yy = fract(((t * (0.02f32 + noise(i, 1) * 0.03f32) + noise(i, 2)): f64)) * h;
			const xx = noise(i, 0) * w + math::sinf64((t * 0.4f32 + noise(i, 3) * 6.28f32): f64): f32 * 14.0f32 * s;
			disc(u, ren, x0 + xx, y0 + h - yy, (1.5f32 + noise(i, 4) * 2.0f32) * s, th.accent, 0.22f32 * fade);
		};
	case mood::scene::EMBERS =>
		glow(u, ren, x0 + w / 2.0f32, y0 + h * 1.05f32, h * 0.5f32, th.accent, 0.8f32 * fade);
		for (let i = 0z; i < 45; i += 1) {
			const life = fract(((t * (0.06f32 + noise(i, 1) * 0.08f32) + noise(i, 2)): f64));
			const xx = w * (0.15f32 + 0.7f32 * noise(i, 0)) + math::sinf64((t * 1.3f32 + noise(i, 3) * 6.28f32): f64): f32 * 16.0f32 * s;
			const yy = h * (1.0f32 - life * 0.9f32);
			disc(u, ren, x0 + xx, y0 + yy, (1.2f32 + noise(i, 4) * 2.0f32) * s, th.accent, (1.0f32 - life) * 0.7f32 * fade);
		};
	case mood::scene::STARS =>
		for (let i = 0z; i < 70; i += 1) {
			const tw = 0.5f32 + 0.5f32 * math::sinf64((t * (0.8f32 + noise(i, 1) * 1.6f32) + noise(i, 2) * 6.28f32): f64): f32;
			disc(u, ren, x0 + noise(i, 0) * w, y0 + noise(i, 3) * h * 0.8f32, (0.8f32 + noise(i, 4) * 1.6f32) * s, snow, (0.15f32 + 0.6f32 * tw) * fade);
		};
	};
};
