// mood: time of day and season, which the theme and the greeting follow.

use fmt;
use os;
use strconv;
use strings;
use time::date;
use unix;
use unix::passwd;

export type part = enum u8 {
	MORNING,
	DAY,
	EVENING,
	NIGHT,
};

export type when = struct {
	month: int,
	day: int,
	hour: int,
};

// Local time. Falls back to UTC where the time zone can't be read.
export fn now() when = {
	// LEVERET_NOW=12-24-19 pretends it is Dec 24th, 19:00 (handy for previewing greetings)
	match (os::getenv("LEVERET_NOW")) {
	case let s: str =>
		match (parse_fake(s)) {
		case let w: when =>
			return w;
		case void => void;
		};
	case void => void;
	};
	let d = date::localnow();
	return when {
		month = date::month(&d),
		day = date::day(&d),
		hour = date::hour(&d),
	};
};

fn parse_fake(s: str) (when | void) = {
	const (m, rest) = strings::cut(s, "-");
	const (d, h) = strings::cut(rest, "-");
	const mi = match (strconv::stoi(m)) {
	case let n: int =>
		yield n;
	case =>
		return void;
	};
	const di = match (strconv::stoi(d)) {
	case let n: int =>
		yield n;
	case =>
		return void;
	};
	const hi = match (strconv::stoi(h)) {
	case let n: int =>
		yield n;
	case =>
		return void;
	};
	if (mi < 1 || mi > 12 || di < 1 || di > 31 || hi < 0 || hi > 23) {
		return void;
	};
	return when { month = mi, day = di, hour = hi };
};

// December to February, plus the run-up to New Year is covered by December itself.
export fn winter(w: when) bool = w.month == 12 || w.month <= 2;

export fn daypart(w: when) part = {
	if (w.hour >= 5 && w.hour < 12) {
		return part::MORNING;
	};
	if (w.hour >= 12 && w.hour < 18) {
		return part::DAY;
	};
	if (w.hour >= 18 && w.hour < 23) {
		return part::EVENING;
	};
	return part::NIGHT;
};

// What decorates the greeting.
export type scene = enum u8 {
	SNOW,
	SUNRISE,
	MOTES,
	EMBERS,
	STARS,
};

export type greeting = struct {
	title: str,
	subtitle: str,
	scene: scene,
};

// Picks the words and the effect. Owned strings: release with greeting_finish.
export fn greet(w: when, name: str) greeting = {
	const p = daypart(w);
	const snowy = winter(w);
	let head = "";
	let sub = "";
	let sc = scene::MOTES;
	if (w.month == 12 && w.day >= 24 && w.day <= 26) {
		head = "Merry Christmas";
		sub = "Warm light, hot tea, good code.";
		sc = scene::SNOW;
	} else if ((w.month == 12 && w.day == 31) || (w.month == 1 && w.day == 1)) {
		head = "Happy New Year";
		sub = "A clean buffer for a new year.";
		sc = scene::SNOW;
	} else switch (p) {
	case part::MORNING =>
		head = if (snowy) "Frosty morning" else "Good morning";
		sub = if (snowy) "Fresh snow, fresh files." else "A fresh start. What are we building?";
		sc = if (snowy) scene::SNOW else scene::SUNRISE;
	case part::DAY =>
		head = if (snowy) "Cozy afternoon" else "Good afternoon";
		sub = if (snowy) "Snow outside, warm code inside." else "Pick up where you left off.";
		sc = if (snowy) scene::SNOW else scene::MOTES;
	case part::EVENING =>
		head = "Good evening";
		sub = if (snowy) "Settle in by the fire." else "Golden hour for refactoring.";
		sc = if (snowy) scene::SNOW else scene::EMBERS;
	case part::NIGHT =>
		head = if (snowy) "Quiet winter night" else "Still up";
		sub = if (snowy) "The world is asleep. The compiler isn't." else "The best bugs are found after midnight.";
		sc = if (snowy) scene::SNOW else scene::STARS;
	};
	const title = if (len(name) > 0) fmt::asprintf("{}, {}", head, name)! else strings::dup(head)!;
	return greeting { title = title, subtitle = sub, scene = sc };
};

export fn greeting_finish(g: *greeting) void = {
	free(g.title);
};

// First name of the user: the first word of the password database's real-name field,
// the login name (capitalized) when that is empty. "" when nothing is known.
export fn user_name() str = {
	let login = "";
	match (os::getenv("USER")) {
	case let u: str =>
		login = u;
	case void => void;
	};
	match (passwd::getuid(unix::getuid())) {
	case let ent: passwd::pwent =>
		defer passwd::pwent_finish(&ent);
		return first_name(ent.comment, ent.username);
	case => void;
	};
	return first_name("", login);
};

// "Ada Lovelace,Room 1,,"  -> "Ada"; "" with login "ada" -> "Ada".
export fn first_name(gecos: str, login: str) str = {
	const (real, _) = strings::cut(gecos, ",");
	const (word, _) = strings::cut(strings::trim(real), " ");
	if (len(word) > 0) {
		return strings::dup(word)!;
	};
	if (len(login) == 0) {
		return strings::dup("")!;
	};
	// capitalize an ASCII first letter, anything else stays as typed
	const b = strings::toutf8(login);
	let out: []u8 = [];
	append(out, if (b[0] >= 'a' && b[0] <= 'z') b[0] - 32 else b[0])!;
	append(out, b[1..]...)!;
	return strings::fromutf8_unsafe(out);
};

@test fn seasons() void = {
	assert(winter(when { month = 12, day = 1, hour = 0 }));
	assert(winter(when { month = 2, day = 28, hour = 0 }));
	assert(!winter(when { month = 3, day = 1, hour = 0 }));
	assert(!winter(when { month = 11, day = 30, hour = 0 }));
};

@test fn day_parts() void = {
	assert(daypart(when { month = 1, day = 1, hour = 4 }) == part::NIGHT);
	assert(daypart(when { month = 1, day = 1, hour = 5 }) == part::MORNING);
	assert(daypart(when { month = 1, day = 1, hour = 12 }) == part::DAY);
	assert(daypart(when { month = 1, day = 1, hour = 22 }) == part::EVENING);
	assert(daypart(when { month = 1, day = 1, hour = 23 }) == part::NIGHT);
};

@test fn names() void = {
	const a = first_name("Ada Lovelace,Room 1,,", "ada");
	defer free(a);
	assert(a == "Ada");
	const b = first_name("", "thresis");
	defer free(b);
	assert(b == "Thresis");
	const c = first_name("Артём Иванов", "x");
	defer free(c);
	assert(c == "Артём");
};

@test fn greetings_follow_the_clock() void = {
	let g = greet(when { month = 1, day = 10, hour = 7 }, "Ada");
	defer greeting_finish(&g);
	assert(g.title == "Frosty morning, Ada");
	assert(g.scene == scene::SNOW);
	let h = greet(when { month = 6, day = 10, hour = 21 }, "");
	defer greeting_finish(&h);
	assert(h.title == "Good evening");
	assert(h.scene == scene::EMBERS);
	let c = greet(when { month = 12, day = 25, hour = 12 }, "Ada");
	defer greeting_finish(&c);
	assert(c.title == "Merry Christmas, Ada");
};
