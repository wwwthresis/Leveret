// The rabbit in the corner of the editor: notices what happens and draws its face.

use mood;
use pet;
use strings;
use theme;
use types::c;

def PET_HOP_MS: u64 = 900;
def PET_FONT_SCALE: f32 = 1.45;
// room left for the drawing of the mascot in the same corner
def PET_MASCOT_W: f32 = 180.0;
// how far the cursor has to be for the eyes to turn all the way
def PET_GAZE_REACH: f32 = 250.0;

type petui = struct {
	p: pet::pet,
	on: bool,
	font: nullable *opaque,
	font_pt: f32,
	// texture of the current face
	tex: nullable *opaque,
	face: str,
	w: f32,
	h: f32,
	// left and right edge of each pupil in the texture, zeroes when the eyes are shut
	eyes: [2](f32, f32),
	mood: pet::mood,
	hop_at: u64,
	// seen last frame, to notice what changed
	doc: size,
	serial: u64,
	running: bool,
	branch: str,
	ahead: size,
};

fn petui_new(on: bool) petui = petui {
	p = pet::new(),
	on = on,
	font = null,
	font_pt = 0.0,
	tex = null,
	face = "",
	w = 0.0,
	h = 0.0,
	eyes = [(0.0, 0.0)...],
	mood = pet::mood::IDLE,
	hop_at = 0,
	doc = 0,
	serial = 0,
	running = false,
	branch = "",
	ahead = 0,
};

fn petui_finish(r: *petui) void = {
	match (r.tex) {
	case let t: *opaque => sdl_destroy_texture(t);
	case null => void;
	};
	match (r.font) {
	case let f: *opaque => close_font(f);
	case null => void;
	};
	drop(r.branch);
};

// Once per frame, before the build output is read.
fn pet_watch(a: *app) void = {
	const r = &a.pet;
	if (!r.on) return;
	const now = sdl_get_ticks();

	const serial = cur(a).ed.last.serial;
	if (r.doc == a.active && serial != r.serial && now - a.last_input < 500) {
		pet::key(&r.p, now);
	};
	r.doc = a.active;
	r.serial = serial;

	const running = a.bp.has_run && a.bp.run.running;
	if (running && !r.running && !a.bp.quiet) {
		pet::build_started(&r.p);
	} else if (!running && r.running) {
		const ok = a.bp.run.code == 0 && a.bp.errors == 0;
		// a passing check after a save is not news
		if (!a.bp.quiet || !ok) pet::build_done(&r.p, ok, now) else r.p.building = false;
	};
	r.running = running;

	// commits and pushes made in the terminal show up as the ahead count moving
	if (a.u.repo is null) return;
	if (r.branch != a.u.git_branch) {
		drop(r.branch);
		r.branch = strings::dup(a.u.git_branch)!;
	} else if (a.u.git_ahead > r.ahead || r.ahead > 0 && a.u.git_ahead == 0 && a.u.git_behind == 0) {
		pet::shipped(&r.p, now);
	};
	r.ahead = a.u.git_ahead;
};

fn pet_render(a: *app, face: str) void = {
	const r = &a.pet;
	const pt = font_pt * a.scale * PET_FONT_SCALE;
	if (r.font_pt != pt) {
		match (r.font) {
		case let f: *opaque => close_font(f);
		case null => void;
		};
		r.font = null;
		match (find_asset("kaomoji.ttf")) {
		case let p: str =>
			defer free(p);
			r.font = open_font(p, pt);
		case void => void;
		};
		r.font_pt = pt;
		r.face = "";
	};
	// faces are static strings, comparing them is cheap
	if (r.face == face) return;
	const font = match (r.font) {
	case let f: *opaque => yield f;
	case null => return;
	};
	match (r.tex) {
	case let t: *opaque => sdl_destroy_texture(t);
	case null => void;
	};
	r.tex = null;
	r.face = face;
	const bytes = strings::toutf8(face);
	const white = color { r = 255, g = 255, b = 255, a = 255 };
	match (ttf_render_text_blended(font, &bytes[0]: *const c::char, len(bytes), white)) {
	case let surf: *opaque =>
		r.tex = sdl_create_texture_from_surface(a.ren, surf);
		sdl_destroy_surface(surf);
	case null => void;
	};
	match (r.tex) {
	case let t: *opaque => sdl_get_texture_size(t, &r.w, &r.h);
	case null => void;
	};

	r.eyes = [(0.0, 0.0)...];
	match (pet::pupils(face)) {
	case let at: ((size, size), (size, size)) =>
		const (left, right) = at;
		r.eyes = [
			(face_width(font, bytes, left.0), face_width(font, bytes, left.1)),
			(face_width(font, bytes, right.0), face_width(font, bytes, right.1)),
		];
	case void => void;
	};
};

fn face_width(font: *opaque, text: []u8, n: size) f32 = {
	let w = 0i, h = 0i;
	ttf_get_string_size(font, &text[0]: *const c::char, n, &w, &h);
	return w: f32;
};

fn pet_slice(a: *app, tex: *opaque, at: *frect, from: f32, to: f32, dx: f32, dy: f32) void = {
	if (to <= from) return;
	const src = frect { x = from, y = 0.0, w = to - from, h = at.h };
	const dst = frect { x = at.x + from + dx, y = at.y + dy, w = src.w, h = src.h };
	sdl_render_texture(a.ren, tex, &src, &dst);
};

// The face is one texture; the pupils are cut out of it and put back a little aside.
fn pet_face(a: *app, tex: *opaque, at: *frect) void = {
	const r = &a.pet;
	const (l0, l1) = r.eyes[0];
	const (r0, r1) = r.eyes[1];
	// no cursor seen yet: look straight ahead
	if (l1 == 0.0f32 || a.u.mx == 0.0f32 && a.u.my == 0.0f32) {
		sdl_render_texture(a.ren, tex, null, at);
		return;
	};
	const s = a.scale;
	const reach = PET_GAZE_REACH * s;
	const dx = pet::gaze(a.u.mx - (at.x + (l0 + r1) / 2.0f32), reach) * 3.0f32 * s;
	const dy = pet::gaze(a.u.my - (at.y + at.h / 2.0f32), reach) * 2.0f32 * s;
	pet_slice(a, tex, at, 0.0, l0, 0.0, 0.0);
	pet_slice(a, tex, at, l1, r0, 0.0, 0.0);
	pet_slice(a, tex, at, r1, at.w, 0.0, 0.0);
	pet_slice(a, tex, at, l0, l1, dx, dy);
	pet_slice(a, tex, at, r0, r1, dx, dy);
};

// Returns how soon to draw again: 1 while it jumps, 0 when only input can change it.
fn pet_draw(a: *app, cv: *canvas, th: *theme::theme) u64 = {
	const r = &a.pet;
	// notification cards pop up in the same corner
	if (!r.on || a.gv.active || len(a.u.cards) > 0) return 0;
	const s = cv.scale;
	const area = a.earea;
	if (area.w < 480.0f32 * s || area.h < 200.0f32 * s) return 0;

	const now = sdl_get_ticks();
	const idle = now - a.last_input;
	const when = mood::now();
	const m = pet::mood_at(&r.p, now, idle, when.hour, when.month);
	if (m != r.mood && pet::hops(m)) r.hop_at = now;
	r.mood = m;
	pet_render(a, pet::face(m, pet::blinking(m, now)));
	const tex = match (r.tex) {
	case let t: *opaque => yield t;
	case null => return 0;
	};

	let lift = 0.0f32;
	const t = now - r.hop_at;
	// it keeps bouncing while the typing flows
	const hopping = pet::hops(m) && (t < PET_HOP_MS || m == pet::mood::FLOW);
	if (hopping) {
		const k = (t % PET_HOP_MS): f32 / PET_HOP_MS: f32;
		// three bounces, each lower than the one before
		const b = (t % PET_HOP_MS * 3 % PET_HOP_MS): f32 / PET_HOP_MS: f32;
		lift = 4.0f32 * b * (1.0f32 - b) * (1.0f32 - k) * 14.0f32 * s;
	};

	// the font is tall because of the ears, the plate hugs only the face
	const pad = 8.0f32 * s;
	const ph = cv.lh + 8.0f32 * s;
	const x = area.ox + area.w - bars_w(&a.v, &area) - PET_MASCOT_W * s - r.w;
	const y = area.oy + area.h - ph - 10.0f32 * s - lift;
	const reacting = m != pet::mood::IDLE && m != pet::mood::SNOW && m != pet::mood::ASLEEP;
	const col = if (m == pet::mood::PETTED) th.accent else th.fg;
	rrect(&a.u, cv.ren, x - pad, y, r.w + 2.0f32 * pad, ph, 10.0f32 * s,
		th.bg, if (reacting) 0.85f32 else 0.6f32);
	sdl_set_texture_color_mod(tex, col.r, col.g, col.b);
	sdl_set_texture_alpha_mod(tex, if (reacting) 255u8 else 210u8);
	// glyphs sit high in the line: the marks below them are Tibetan and deep
	const dst = frect { x = x, y = y + (ph - r.h) / 2.0f32 + r.h * 0.12f32, w = r.w, h = r.h };
	pet_face(a, tex, &dst);
	add_hit(&a.u, action::PET, 0, x - pad, y, r.w + 2.0f32 * pad, ph);

	if (hopping) return 1;
	return pet::next_change(&r.p, now, idle, when.hour);
};
