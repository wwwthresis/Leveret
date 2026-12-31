// activity: a year of commits as a grid of weeks.

use strconv;
use strings;

export def WEEKS: size = 53;
export def DAYS: size = WEEKS * 7;

export type grid = struct {
	// day numbers (days since 1970-01-01) of the first cell, a Monday, and of today
	first: i64,
	today: i64,
	counts: [DAYS]u32,
	total: size,
	busiest: u32,
	// days in a row ending today or yesterday
	streak: size,
};

// Howard Hinnant's days_from_civil.
export fn day_number(y: int, m: int, d: int) i64 = {
	const y = (if (m <= 2) y - 1 else y): i64;
	const era = (if (y >= 0) y else y - 399) / 400;
	const yoe = y - era * 400;
	const mp = ((m + 9) % 12): i64;
	const doy = (153 * mp + 2) / 5 + d: i64 - 1;
	const doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	return era * 146097 + doe - 719468;
};

export fn civil(n: i64) (int, int, int) = {
	const z = n + 719468;
	const era = (if (z >= 0) z else z - 146096) / 146097;
	const doe = z - era * 146097;
	const yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
	const doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
	const mp = (5 * doy + 2) / 153;
	const d = doy - (153 * mp + 2) / 5 + 1;
	const m = if (mp < 10) mp + 3 else mp - 9;
	const y = yoe + era * 400 + (if (m <= 2) 1 else 0);
	return (y: int, m: int, d: int);
};

// 0 is Monday; 1970-01-01 was a Thursday.
export fn weekday(n: i64) size = ((n + 3) % 7): size;

fn parse_day(s: str) (i64 | void) = {
	const b = strings::toutf8(s);
	if (len(b) != 10 || b[4] != '-' || b[7] != '-') return;
	const y = match (strconv::stoi(strings::fromutf8_unsafe(b[..4]))) {
	case let v: int => yield v;
	case => return;
	};
	const m = match (strconv::stoi(strings::fromutf8_unsafe(b[5..7]))) {
	case let v: int => yield v;
	case => return;
	};
	const d = match (strconv::stoi(strings::fromutf8_unsafe(b[8..]))) {
	case let v: int => yield v;
	case => return;
	};
	if (m < 1 || m > 12 || d < 1 || d > 31) return;
	return day_number(y, m, d);
};

// dates: one YYYY-MM-DD per commit, as `git log --date=short --format=%ad` prints them.
export fn build(dates: []u8, today: i64) grid = {
	let g = grid {
		first = today - weekday(today): i64 - (WEEKS - 1): i64 * 7,
		today = today,
		counts = [0...],
		total = 0,
		busiest = 0,
		streak = 0,
	};
	let start = 0z;
	for (let i = 0z; i <= len(dates); i += 1) {
		if (i < len(dates) && dates[i] != '\n') continue;
		const line = strings::fromutf8_unsafe(dates[start..i]);
		start = i + 1;
		match (parse_day(line)) {
		case let n: i64 =>
			if (n < g.first || n > today) continue;
			const k = (n - g.first): size;
			g.counts[k] += 1;
			g.total += 1;
			if (g.counts[k] > g.busiest) g.busiest = g.counts[k];
		case void => void;
		};
	};

	let k = (today - g.first): size;
	// an empty today does not break the streak yet
	if (g.counts[k] == 0 && k > 0) k -= 1;
	for (g.counts[k] > 0) {
		g.streak += 1;
		if (k == 0) break;
		k -= 1;
	};
	return g;
};

// Shade of a cell, 0 (nothing) to 4 (as busy as the busiest day).
export fn level(count: u32, busiest: u32) size = {
	if (count == 0 || busiest == 0) return 0;
	const l = (count: size * 4 + busiest: size - 1) / busiest: size;
	return if (l > 4) 4z else l;
};
