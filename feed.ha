// Announcements from the project's news.json, fetched once at start with curl.

use builder;
use config;
use news;
use session;
use strings;

fn feed_idle() builder::run = builder::run {
	cmd = "", fd = -1, pid = 0, out = [], running = false, code = 0, truncated = false, eof = true,
};

def FEED_EVERY: u64 = 30 * 60 * 1000;

fn feed_start(a: *app, cfg: *config::config) void = {
	const url = cfg.news_url;
	// the url ends up inside single quotes in a shell command
	if (!cfg.news || !strings::hasprefix(url, "https://") || strings::contains(url, "'")) {
		return;
	};
	free(a.feed_url);
	a.feed_url = strings::dup(url)!;
	feed_launch(a);
};

fn feed_launch(a: *app) void = {
	a.feed_next = sdl_get_ticks() + FEED_EVERY;
	const cmd = strings::concat("curl -fsSL --max-time 8 '", a.feed_url, "'")!;
	defer free(cmd);
	match (builder::start(cmd, "/")) {
	case let r: builder::run =>
		a.feed = r;
	case str => void;
	};
};

// Milliseconds until the next check while idle, 0 when there is nothing to wait for.
fn feed_wake(a: *app) u32 = {
	if (len(a.feed_url) == 0 || a.feed.running) {
		return 0;
	};
	const now = sdl_get_ticks();
	if (now >= a.feed_next) {
		return 1;
	};
	const left = a.feed_next - now;
	return if (left > 60000) 60000 else left: u32;
};

fn feed_tick(a: *app) bool = {
	if (!a.feed.running) {
		if (len(a.feed_url) > 0 && sdl_get_ticks() >= a.feed_next) {
			feed_launch(a);
			return a.feed.running;
		};
		return false;
	};
	const over = builder::poll(&a.feed);
	if (!over || a.feed.running) {
		return over;
	};
	// no curl, no network or a bad answer: stay quiet, it is only news
	if (a.feed.code == 0) {
		feed_show(a);
	};
	builder::finish(&a.feed);
	a.feed = feed_idle();
	return true;
};

fn feed_show(a: *app) void = {
	const src = match (strings::fromutf8(a.feed.out)) {
	case let s: str =>
		yield s;
	case =>
		return;
	};
	const items = news::parse(src);
	defer news::finish(items);
	let log = session::feed_seen();
	defer free(log);
	let shown = 0z;
	for (let it .. items) {
		if (news::seen(log, it.id)) {
			continue;
		};
		if (shown < 3) {
			ui_notify(&a.u, it.level, "news", it.title, it.body, action::NONE, true, it.sticky);
			shown += 1;
		};
		const next = news::remember(log, it.id);
		free(log);
		log = next;
	};
	if (shown > 0) {
		session::feed_save(log);
	};
};
