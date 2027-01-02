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
// how far the cursor has to be for it to turn all the way
def PET_LOOK_REACH: f32 = 250.0;
def PET_SHY_RADIUS: f32 = 55.0;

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
	// left and right edge of each pupil and of the muzzle in the texture, zeroes when there
	// is nothing to move
	eyes: [2](f32, f32),
	muzzle: (f32, f32),
	ears: nullable *opaque,
	ears_w: f32,
	ears_h: f32,
	// where it is turned, -1 to 1, and when that was last moved
	lx: f32,
	ly: f32,
	frame: u64,
	mood: pet::mood,
	hop_at: u64,
	// seen last frame, to notice what changed
	doc: size,
	serial: u64,
	running: bool,
	branch: str,
	ahead: size,
	// what was open last frame; nothing is news on the very first one
	shown: shown,
	primed: bool,
};

type shown = struct {
	term: bool,
	build: bool,
	git: bool,
	find: bool,
	preview: bool,
	split: bool,
	tabs: size,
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
	muzzle = (0.0, 0.0),
	ears = null,
	ears_w = 0.0,
	ears_h = 0.0,
	lx = 0.0,
	ly = 0.0,
	frame = 0,
	mood = pet::mood::IDLE,
	hop_at = 0,
	doc = 0,
	serial = 0,
	running = false,
	branch = "",
	ahead = 0,
	shown = shown { ... },
	primed = false,
};

fn petui_finish(r: *petui) void = {
	match (r.tex) {
	case let t: *opaque => sdl_destroy_texture(t);
	case null => void;
	};
	match (r.ears) {
	case let t: *opaque => sdl_destroy_texture(t);
	case null => void;
	};
	match (r.font) {
	case let f: *opaque => close_font(f);
	case null => void;
	};
	drop(r.branch);
};

fn pet_notice(a: *app, now: u64) void = {
	const r = &a.pet;
	const cur_ui = shown {
		term = a.term.open,
		build = a.bp.open,
		git = a.u.sb_mode == 1,
		find = a.u.find,
		preview = previewing(a),
		split = a.split,
		tabs = len(a.docs),
	};
	const was = r.shown;
	r.shown = cur_ui;
	if (!r.primed) {
		r.primed = true;
		return;
	};
	if (cur_ui.tabs > was.tabs) {
		const m = if (len(cur(a).path) == 0) pet::mood::NEW_TAB else pet::mood::FILE;
		pet::opened(&r.p, m, now);
	};
	if (cur_ui.split && !was.split) pet::opened(&r.p, pet::mood::SPLIT, now);
	// switching tabs can land on a preview that was already on, that is no news
	if (cur_ui.preview && !was.preview && cur_ui.tabs == was.tabs) pet::opened(&r.p, pet::mood::PREVIEW, now);
	if (cur_ui.find && !was.find) pet::opened(&r.p, pet::mood::FIND, now);
	if (cur_ui.git && !was.git) pet::opened(&r.p, pet::mood::GIT, now);
	if (cur_ui.term && !was.term) pet::opened(&r.p, pet::mood::TERMINAL, now);
	if (cur_ui.build && !was.build) pet::opened(&r.p, pet::mood::BUILD_PANEL, now);
};

// Once per frame, before the build output is read.
fn pet_watch(a: *app) void = {
	const r = &a.pet;
	if (!r.on) return;
	const now = sdl_get_ticks();
	// first, so that a build that opens its panel shows the build, not the panel
	pet_notice(a, now);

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

fn pet_text(a: *app, font: nullable *opaque, text: str) nullable *opaque = {
	const font = match (font) {
	case let f: *opaque => yield f;
	case null => return null;
	};
	const bytes = strings::toutf8(text);
	const white = color { r = 255, g = 255, b = 255, a = 255 };
	match (ttf_render_text_blended(font, &bytes[0]: *const c::char, len(bytes), white)) {
	case let surf: *opaque =>
		const tex = sdl_create_texture_from_surface(a.ren, surf);
		sdl_destroy_surface(surf);
		return tex;
	case null => return null;
	};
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
		match (r.ears) {
		case let t: *opaque => sdl_destroy_texture(t);
		case null => void;
		};
		r.ears = pet_text(a, r.font, "∩ ∩");
		match (r.ears) {
		case let t: *opaque => sdl_get_texture_size(t, &r.ears_w, &r.ears_h);
		case null => void;
		};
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
	r.tex = pet_text(a, font, face);
	r.face = face;
	const bytes = strings::toutf8(face);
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
	r.muzzle = (0.0, 0.0);
	match (pet::muzzle(face)) {
	case let at: (size, size) =>
		r.muzzle = (face_width(font, bytes, at.0), face_width(font, bytes, at.1));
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

// The face is one texture; the muzzle and then the pupils are cut out of it and put back a
// little further the way it is looking.
fn pet_face(a: *app, tex: *opaque, at: *frect) void = {
	const r = &a.pet;
	const (m0, m1) = r.muzzle;
	if (m1 == 0.0f32) {
		sdl_render_texture(a.ren, tex, null, at);
		return;
	};
	const dx = r.lx * 3.0f32 * a.scale;
	const dy = r.ly * 2.0f32 * a.scale;
	pet_slice(a, tex, at, 0.0, m0, 0.0, 0.0);
	pet_slice(a, tex, at, m1, at.w, 0.0, 0.0);
	const (l0, l1) = r.eyes[0];
	const (r0, r1) = r.eyes[1];
	if (l1 == 0.0f32) {
		pet_slice(a, tex, at, m0, m1, dx, dy);
		return;
	};
	pet_slice(a, tex, at, m0, l0, dx, dy);
	pet_slice(a, tex, at, l1, r0, dx, dy);
	pet_slice(a, tex, at, r1, m1, dx, dy);
	// the eyes are deeper in than the muzzle, so they travel further
	pet_slice(a, tex, at, l0, l1, dx * 2.0f32, dy * 2.0f32);
	pet_slice(a, tex, at, r0, r1, dx * 2.0f32, dy * 2.0f32);
};

// Returns how soon to draw again: 1 while it moves, 0 when only input can change it.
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
	let m = pet::mood_at(&r.p, now, idle, when.hour, when.month);

	// where it rests, before any leaning or jumping: what the cursor is measured from
	const ph = cv.lh + 8.0f32 * s;
	const cx = area.ox + area.w - bars_w(&a.v, &area) - PET_MASCOT_W * s - r.w / 2.0f32;
	const cy = area.oy + area.h - ph / 2.0f32 - 10.0f32 * s;
	// no cursor seen yet, or asleep: face forward
	const seen = (a.u.mx != 0.0f32 || a.u.my != 0.0f32) && m != pet::mood::ASLEEP;
	const ax = a.u.mx - cx;
	const ay = a.u.my - cy;
	const near = PET_SHY_RADIUS * s;
	m = pet::shy(m, seen && ax * ax + ay * ay < near * near);
	const tx = if (seen) pet::gaze(ax, PET_LOOK_REACH * s) else 0.0f32;
	const ty = if (seen) pet::gaze(ay, PET_LOOK_REACH * s) else 0.0f32;
	// a long sleep between frames must not turn into one jump
	const dt = if (now - r.frame > 33) 33u64 else now - r.frame;
	r.frame = now;
	r.lx = pet::follow(r.lx, tx, dt);
	r.ly = pet::follow(r.ly, ty, dt);
	const turning = r.lx != tx || r.ly != ty;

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

	// the font is tall because of the ears, the plate hugs only what is visible
	const pad = 8.0f32 * s;
	const head_room = r.ears_h * 0.5f32;
	const rest_x = cx - r.w / 2.0f32;
	const rest_y = cy - ph / 2.0f32;
	// the whole rabbit leans after the cursor
	const x = rest_x + r.lx * 5.0f32 * s;
	const y = rest_y + r.ly * 3.0f32 * s - lift;
	const words = pet::phrase(m);
	const words_w = if (len(words) == 0) 0.0f32 else text_w(&a.u, cv, words) + pad;
	const reacting = m != pet::mood::IDLE && m != pet::mood::SNOW && m != pet::mood::ASLEEP;
	const col = if (m == pet::mood::PETTED) th.accent else th.fg;
	rrect(&a.u, cv.ren, x - pad - words_w, y - head_room, r.w + 2.0f32 * pad + words_w, ph + head_room,
		10.0f32 * s, th.bg, if (reacting) 0.85f32 else 0.6f32);
	if (len(words) > 0) {
		draw_text(&a.u, cv, words, x - words_w, y + (ph - cv.lh) / 2.0f32, th.fg, 0.75f32);
	};
	match (r.ears) {
	case let ears: *opaque =>
		// ears swing furthest
		const droop = if (pet::ears_down(m)) 5.0f32 * s else 0.0f32;
		// over the head, not over the middle of whatever trails after the face
		const (m0, m1) = r.muzzle;
		const head = if (m1 == 0.0f32) r.w / 2.0f32 else (m0 + m1) / 2.0f32;
		const at = frect {
			x = x + head - r.ears_w / 2.0f32 + r.lx * 4.0f32 * s,
			y = y - r.ears_h * 0.62f32 + 9.0f32 * s + droop + r.ly * 2.0f32 * s,
			w = r.ears_w,
			h = r.ears_h,
		};
		sdl_set_texture_color_mod(ears, col.r, col.g, col.b);
		sdl_set_texture_alpha_mod(ears, if (reacting) 255u8 else 210u8);
		sdl_render_texture(cv.ren, ears, null, &at);
	case null => void;
	};
	sdl_set_texture_color_mod(tex, col.r, col.g, col.b);
	sdl_set_texture_alpha_mod(tex, if (reacting) 255u8 else 210u8);
	// glyphs sit high in the line: the marks below them are Tibetan and deep
	const dst = frect { x = x, y = y + (ph - r.h) / 2.0f32 + r.h * 0.12f32, w = r.w, h = r.h };
	pet_face(a, tex, &dst);
	// the button stays put, a target that dodges the cursor is no fun
	add_hit(&a.u, action::PET, 0, rest_x - pad, rest_y - head_room, r.w + 2.0f32 * pad, ph + head_room);

	if (hopping || turning) return 1;
	return pet::next_change(&r.p, now, idle, when.hour);
};
