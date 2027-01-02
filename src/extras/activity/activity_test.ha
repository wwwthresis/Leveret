use strings;

@test fn calendar_math() void = {
	assert(day_number(1970, 1, 1) == 0);
	assert(day_number(2026, 12, 31) == 20818);
	const (y, m, d) = civil(day_number(2028, 2, 29));
	assert(y == 2028 && m == 2 && d == 29);
	// a Thursday
	assert(weekday(day_number(2026, 12, 31)) == 3);
};

@test fn counts_and_streak() void = {
	const today = day_number(2026, 12, 31);
	const g = build(strings::toutf8(
		"2026-12-30\n2026-12-30\n2026-12-29\n2026-12-27\n2020-01-01\nrubbish\n"), today);
	assert(g.total == 4);
	assert(g.busiest == 2);
	assert(g.streak == 2);
	assert(weekday(g.first) == 0);
	assert(g.counts[(today - 1 - g.first): size] == 2);
};

@test fn empty_history() void = {
	const g = build([], day_number(2026, 1, 1));
	assert(g.total == 0 && g.streak == 0);
};

@test fn shades() void = {
	assert(level(0, 8) == 0);
	assert(level(1, 8) == 1);
	assert(level(8, 8) == 4);
	assert(level(1, 1) == 4);
};
