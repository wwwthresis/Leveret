// The activity window: a year of the project's commits as a grid of days.

use activity;
use fmt;
use git;
use theme;
use time::date;

type activityui = struct {
	g: activity::grid,
};

fn activity_open(a: *app) void = {
	const r = match (a.g.repo) {
	case let r: *git::repo => yield r;
	case null =>
		if (len(a.g.locked) > 0) {
			git_ask_trust(a);
			return;
		};
		say(a, "Activity needs a git repository");
		return;
	};
	const d = date::localnow();
	const today = activity::day_number(date::year(&d), date::month(&d), date::day(&d));
	const out = git::commit_dates(r);
	defer free(out);
	a.act.g = activity::build(out, today);
	a.u.activity = true;
};

const month_names: [_]str = [
	"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];

fn activity_draw(a: *app, cv: *canvas, th: *theme::theme) void = {
	if (!a.u.activity) return;
	const u = &a.u;
	const g = &a.act.g;
	const s = cv.scale;
	const ren = cv.ren;
	dim_window(cv, 0.45f32);
	add_hit(u, action::CLOSE_ACTIVITY, 0, 0.0, 0.0, cv.w, cv.h);

	const left = text_w(u, cv, "Wed") + 14.0f32 * s;
	const margin = 24.0f32 * s;
	let cell = (cv.w - 40.0f32 * s - 2.0f32 * margin - left) / activity::WEEKS: f32;
	if (cell > 17.0f32 * s) cell = 17.0f32 * s;
	let bw = left + cell * activity::WEEKS: f32 + 2.0f32 * margin;
	const bh = cv.lh * 4.0f32 + cell * 7.0f32 + 2.0f32 * margin;
	const bx = (cv.w - bw) / 2.0f32;
	const by = (cv.h - bh) / 2.0f32;
	rrect(u, ren, bx - 1.5f32 * s, by - 1.5f32 * s, bw + 3.0f32 * s, bh + 3.0f32 * s, 17.0f32 * s, th.accent, 0.45f32);
	rrect(u, ren, bx, by, bw, bh, 16.0f32 * s, panel_color(th, 0.08f32), 1.0f32);
	// clicks inside the box must not close it
	add_hit(u, action::NONE, 0, bx, by, bw, bh);

	const dim = mix(th.fg, th.bg, 0.4f32);
	draw_text(u, cv, "Activity", bx + margin, by + margin, th.accent, 1.0f32);

	const gx = bx + margin + left;
	const gy = by + margin + cv.lh * 2.2f32;
	const day_labels: [_]str = ["Mon", "Wed", "Fri"];
	for (let i = 0z; i < len(day_labels); i += 1) {
		const y = gy + cell * (i * 2): f32 + (cell - cv.lh) / 2.0f32;
		draw_text(u, cv, day_labels[i], bx + margin, y, dim, 0.8f32);
	};

	const gap = 2.0f32 * s;
	const last = (g.today - g.first): size;
	let month = 0;
	let label_end = 0.0f32;
	let hover: (size | void) = void;
	for (let k = 0z; k <= last; k += 1) {
		const x = gx + (k / 7): f32 * cell;
		const y = gy + (k % 7): f32 * cell;
		if (k % 7 == 0) {
			const (_, m, _) = activity::civil(g.first + k: i64);
			// a few days of last year's month would push out the next name
			const (_, later, _) = activity::civil(g.first + k: i64 + 14);
			if (m != month && x >= label_end && (k != 0 || later == m)) {
				draw_text(u, cv, month_names[m - 1], x, gy - cv.lh - 2.0f32 * s, dim, 0.8f32);
				label_end = x + text_w(u, cv, month_names[m - 1]) + 6.0f32 * s;
			};
			month = m;
		};
		const level = activity::level(g.counts[k], g.busiest);
		const col = if (level == 0) panel_color(th, 0.18f32)
			else mix(panel_color(th, 0.18f32), th.accent, 0.25f32 + 0.25f32 * (level - 1): f32);
		fill(ren, x, y, cell - gap, cell - gap, col, 1.0f32);
		if (u.mx >= x && u.mx < x + cell && u.my >= y && u.my < y + cell) {
			hover = k;
			fill(ren, x, y + cell - gap, cell - gap, gap, th.fg, 0.9f32);
		};
	};

	const info = match (hover) {
	case let k: size =>
		const (y, m, d) = activity::civil(g.first + k: i64);
		yield fmt::asprintf("{} {} {}: {} commit{}", d, month_names[m - 1], y,
			g.counts[k], if (g.counts[k] == 1) "" else "s")!;
	case void =>
		yield fmt::asprintf("{} commit{} in the last year  ·  streak: {} day{}",
			g.total, if (g.total == 1) "" else "s",
			g.streak, if (g.streak == 1) "" else "s")!;
	};
	defer free(info);
	draw_text(u, cv, info, bx + margin, gy + cell * 7.0f32 + cv.lh * 0.6f32, th.fg, 0.9f32);
};
