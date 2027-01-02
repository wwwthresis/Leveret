// pet: the little rabbit made of characters. What it feels is decided here, the GUI only draws it.

use bytes;
use strings;

export type mood = enum u8 {
	IDLE,
	TYPING,
	// typing without a pause for a while
	FLOW,
	SAVED,
	BUILDING,
	PASSED,
	FAILED,
	SHIPPED,
	YAWN,
	ASLEEP,
	SNOW,
	PETTED,
	// the cursor came close
	SHY,
	// something was just opened
	TERMINAL,
	BUILD_PANEL,
	NEW_TAB,
	FILE,
	GIT,
	FIND,
	PREVIEW,
	SPLIT,
};

def TYPING_MS: u64 = 1500;
def FLOW_AFTER_MS: u64 = 20000;
def SLEEP_AFTER_MS: u64 = 120000;
def BLINK_EVERY_MS: u64 = 4000;
def BLINK_MS: u64 = 150;
// how quickly it turns after the cursor, larger is lazier
def FOLLOW_MS: f32 = 90.0;

export type pet = struct {
	// a short reaction and when it wears off
	react: mood,
	since: u64,
	until: u64,
	building: bool,
	// last keystroke and when the current run of typing began
	typed: u64,
	run_start: u64,
};

export fn new() pet = pet {
	react = mood::IDLE,
	since = 0,
	until = 0,
	building = false,
	typed = 0,
	run_start = 0,
};

export fn key(p: *pet, now: u64) void = {
	if (p.typed == 0 || now - p.typed > TYPING_MS) p.run_start = now;
	p.typed = now;
};

fn react(p: *pet, m: mood, now: u64, ms: u64) void = {
	p.react = m;
	p.since = now;
	p.until = now + ms;
};

export fn saved(p: *pet, now: u64) void = {
	// a save must not hide the news about a build or a push
	if (now < p.until && p.react != mood::SAVED) return;
	react(p, mood::SAVED, now, 1500);
};

export fn build_started(p: *pet) void = {
	p.building = true;
	p.until = 0;
};

export fn build_done(p: *pet, ok: bool, now: u64) void = {
	p.building = false;
	if (ok) react(p, mood::PASSED, now, 3000) else react(p, mood::FAILED, now, 8000);
};

// a commit or a push
export fn shipped(p: *pet, now: u64) void = react(p, mood::SHIPPED, now, 3500);

// m is one of the "just opened" moods
export fn opened(p: *pet, m: mood, now: u64) void = {
	// news about a build or a push matters more than a panel sliding out
	if (now < p.until && (p.react == mood::PASSED || p.react == mood::FAILED || p.react == mood::SHIPPED)) {
		return;
	};
	react(p, m, now, 2000);
};

// What it says about a mood, "" for the ones the face tells well enough.
export fn phrase(m: mood) str = switch (m) {
case mood::TERMINAL => yield "terminal!";
case mood::BUILD_PANEL => yield "build time";
case mood::NEW_TAB => yield "blank page";
case mood::FILE => yield "let's read";
case mood::GIT => yield "git check";
case mood::FIND => yield "looking...";
case mood::PREVIEW => yield "pretty!";
case mood::SPLIT => yield "side by side";
case => yield "";
};

export fn pat(p: *pet, now: u64) void = react(p, mood::PETTED, now, 2500);

// idle is the time since the last input of any kind
export fn mood_at(p: *pet, now: u64, idle: u64, hour: int, month: int) mood = {
	if (now < p.until) return p.react;
	if (p.building) return mood::BUILDING;
	if (p.typed != 0 && now - p.typed < TYPING_MS) {
		return if (now - p.run_start >= FLOW_AFTER_MS) mood::FLOW else mood::TYPING;
	};
	if (idle >= SLEEP_AFTER_MS) return mood::ASLEEP;
	// a yawn now and then in the small hours
	if (hour < 5 && now % 20000 < 2000) return mood::YAWN;
	if (month == 12) return mood::SNOW;
	return mood::IDLE;
};

// only a resting rabbit gets bashful, news and sleep come first
export fn shy(m: mood, near: bool) mood =
	if (near && (m == mood::IDLE || m == mood::SNOW)) mood::SHY else m;

export fn blinking(m: mood, now: u64) bool =
	(m == mood::IDLE || m == mood::SNOW) && now % BLINK_EVERY_MS >= BLINK_EVERY_MS - BLINK_MS;

export fn face(m: mood, blink: bool) str = {
	if (blink) {
		return if (m == mood::SNOW) "૮꒰ ˶- ༝ -˶ ꒱ა ❄" else "૮꒰ ˶- ༝ -˶ ꒱ა";
	};
	return switch (m) {
	case mood::IDLE => yield "૮꒰ ˶• ༝ •˶ ꒱ა";
	case mood::TYPING => yield "૮꒰ ˶• ˕ •˶ ꒱ა";
	case mood::FLOW => yield "૮꒰ ˶> ˕ <˶ ꒱ა";
	case mood::SAVED => yield "૮꒰ ˶ᵔ ᵕ ᵔ˶ ꒱ა";
	case mood::BUILDING => yield "૮꒰ ˶• ༝ •˶ ꒱ა ･･･";
	case mood::PASSED => yield "૮꒰ ˶ᵔ ᗜ ᵔ˶ ꒱ა ♪";
	case mood::FAILED => yield "૮꒰ ˶╥ ﹏ ╥˶ ꒱ა";
	case mood::SHIPPED => yield "૮꒰ ˶ˆ ᗜ ˆ˶ ꒱ა ✧";
	case mood::YAWN => yield "૮꒰ ˶- o -˶ ꒱ა";
	case mood::ASLEEP => yield "૮꒰ ˶- ˕ -˶ ꒱ა zZ";
	case mood::SNOW => yield "૮꒰ ˶• ༝ •˶ ꒱ა ❄";
	case mood::PETTED => yield "૮꒰ྀི∩´ ᵕ `∩꒱ྀིა ♡";
	case mood::SHY => yield "૮꒰ ˶> ᵕ <˶ ꒱ა ♡";
	case mood::TERMINAL => yield "૮꒰ ˶• ˕ •˶ ꒱ა ✧";
	case mood::BUILD_PANEL => yield "૮꒰ ˶• ᗜ •˶ ꒱ა";
	case mood::NEW_TAB => yield "૮꒰ ˶• o •˶ ꒱ა";
	case mood::FILE => yield "૮꒰ ˶ᵔ ᵕ ᵔ˶ ꒱ა";
	case mood::GIT => yield "૮꒰ ˶• ˕ •˶ ꒱ა";
	case mood::FIND => yield "૮꒰ ˶• o •˶ ꒱ა ･･･";
	case mood::PREVIEW => yield "૮꒰ ˶ˆ ᵕ ˆ˶ ꒱ა ♪";
	case mood::SPLIT => yield "૮꒰ ˶ᵔ ᗜ ᵔ˶ ꒱ა";
	};
};

// Byte ranges of the two pupils. Closed eyes have nothing to turn.
export fn pupils(face: str) (((size, size), (size, size)) | void) = {
	const hay = strings::toutf8(face);
	const dot = strings::toutf8("•");
	const first = match (bytes::index(hay, dot)) {
	case let i: size => yield i;
	case void => return;
	};
	const from = first + len(dot);
	match (bytes::index(hay[from..], dot)) {
	case let i: size => return ((first, from), (from + i, from + i + len(dot)));
	case void => return;
	};
};

// How far a pupil turns towards something d away: -1 to 1, all the way at reach.
export fn gaze(d: f32, reach: f32) f32 = {
	const k = d / reach;
	return if (k < -1.0) -1.0f32 else if (k > 1.0) 1.0f32 else k;
};

// One step of the turn from `at` towards `to`, the same speed at any frame rate.
export fn follow(at: f32, to: f32, dt: u64) f32 = {
	const next = at + (to - at) * (dt: f32 / (dt: f32 + FOLLOW_MS));
	const left = to - next;
	// land on the target, or an idle window would creep towards it forever
	return if (left < 0.01 && left > -0.01) to else next;
};

// Bytes between the cheeks' outline: the part that turns like a muzzle. Faces with paws over
// it move as one piece.
export fn muzzle(face: str) ((size, size) | void) = {
	const hay = strings::toutf8(face);
	const open = strings::toutf8("꒰ ");
	const from = match (bytes::index(hay, open)) {
	case let i: size => yield i + len(open);
	case void => return;
	};
	match (bytes::index(hay[from..], strings::toutf8(" ꒱"))) {
	case let n: size => return (from, from + n);
	case void => return;
	};
};

// ears droop when there is nothing to be cheerful about
export fn ears_down(m: mood) bool =
	m == mood::FAILED || m == mood::ASLEEP || m == mood::YAWN || m == mood::SHY;

// happy moods jump
export fn hops(m: mood) bool =
	m == mood::FLOW || m == mood::SAVED || m == mood::PASSED || m == mood::SHIPPED || m == mood::PETTED;

// How long the face can stay as it is, so that an idle window keeps sleeping. 0: until input.
export fn next_change(p: *pet, now: u64, idle: u64, hour: int) u64 = {
	if (now < p.until) return p.until - now;
	if (p.typed != 0 && now - p.typed < TYPING_MS) return TYPING_MS - (now - p.typed);
	if (p.building || idle >= SLEEP_AFTER_MS) return 0;
	const r = now % BLINK_EVERY_MS;
	let next = if (r < BLINK_EVERY_MS - BLINK_MS) BLINK_EVERY_MS - BLINK_MS - r else BLINK_EVERY_MS - r;
	if (hour < 5) {
		const y = now % 20000;
		const edge = if (y < 2000) 2000 - y else 20000 - y;
		if (edge < next) next = edge;
	};
	if (SLEEP_AFTER_MS - idle < next) next = SLEEP_AFTER_MS - idle;
	return next;
};
