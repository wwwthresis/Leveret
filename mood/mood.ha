// mood: time of day and season, which the theme and the greeting follow.

use time::date;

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
	let d = date::localnow();
	return when {
		month = date::month(&d),
		day = date::day(&d),
		hour = date::hour(&d),
	};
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
