use fmt;
use fs;
use io;
use os;
use strconv;
use strings;

// Settings from ~/.config/leveret/config: one `key = value` per line, '#' starts a comment.
export type config = struct {
	// Font file; empty means search the usual places.
	font: str,
	// Extra font for characters the main one lacks, tried before the built-in list.
	fallback_font: str,
	// Editor text size in points; 0 keeps the built-in size.
	font_size: f32,
	// Columns a tab stop spans; 0 keeps the built-in width.
	tab_width: size,
	// Indent unit used when the file doesn't show one; empty means the language default.
	indent: str,
	// Window opacity in percent; -1 keeps the theme's.
	opacity: i32,
	restore_session: bool,
	// "auto" (Hearth in winter, else the system scheme), "default" (follow the system scheme),
	// or the name of a built-in theme or of a file in the themes folder.
	theme: str,
	// Language servers on or off.
	lsp: bool,
	// Git marks in the tree and gutter, and the blame text after the cursor line.
	git: bool,
	git_blame: bool,
	// The little rabbit in the corner.
	pet: bool,
	// Code minimap next to the scrollbar.
	minimap: bool,
	// Soft wrap: 0 for prose files only, 1 always, 2 never.
	wrap: u8,
	// Fetch announcements from news_url at start.
	news: bool,
	news_url: str,
	// Commands for Ctrl+Shift+B and for the check after a save; empty means look at the project.
	build: str,
	check: str,
	// `lsp.<language> = command` overrides; an empty command switches that language off.
	servers: []server,
	// Lines that couldn't be understood, for the caller to report.
	problems: []str,
};

export type server = struct { lang: str, cmd: str };

const SPACES: [_]str = ["", " ", "  ", "   ", "    ", "     ", "      ", "       ", "        "];

def NEWS_URL: str = "https://raw.githubusercontent.com/wwwthresis/Leveret/main/news.json";

export fn new() config = config {
	font = "",
	fallback_font = "",
	font_size = 0.0,
	tab_width = 0,
	indent = "",
	opacity = -1,
	restore_session = true,
	theme = strings::dup("auto")!,
	lsp = true,
	git = true,
	git_blame = true,
	pet = true,
	minimap = true,
	wrap = 0,
	news = true,
	news_url = strings::dup(NEWS_URL)!,
	build = strings::dup("")!,
	check = strings::dup("")!,
	servers = [],
	problems = [],
};

export fn finish(c: *config) void = {
	free(c.font);
	free(c.fallback_font);
	free(c.theme);
	free(c.build);
	free(c.check);
	free(c.news_url);
	for (let sv .. c.servers) {
		free(sv.lang);
		free(sv.cmd);
	};
	free(c.servers);
	for (let i = 0z; i < len(c.problems); i += 1) {
		free(c.problems[i]);
	};
	free(c.problems);
};

// $XDG_CONFIG_HOME/leveret or ~/.config/leveret ("" when there is no home).
export fn config_dir() str = base_dir("XDG_CONFIG_HOME", ".config");

// $XDG_STATE_HOME/leveret or ~/.local/state/leveret.
// Where theme files live.
export fn themes_dir() str = {
	const base = config_dir();
	defer free(base);
	if (len(base) == 0) {
		return strings::dup("")!;
	};
	return strings::concat(base, "/themes")!;
};

export fn state_dir() str = base_dir("XDG_STATE_HOME", ".local/state");

fn base_dir(var: str, fallback: str) str = {
	match (os::getenv(var)) {
	case let s: str =>
		if (len(s) > 0) {
			return fmt::asprintf("{}/leveret", s)!;
		};
	case void => void;
	};
	match (os::getenv("HOME")) {
	case let h: str =>
		if (len(h) > 0) {
			return fmt::asprintf("{}/{}/leveret", h, fallback)!;
		};
	case void => void;
	};
	return "";
};

// Reads the config file; a missing file just gives the defaults.
export fn load() config = {
	let c = new();
	const dir = config_dir();
	defer free(dir);
	if (len(dir) == 0) {
		return c;
	};
	const path = fmt::asprintf("{}/config", dir)!;
	defer free(path);
	const f = match (os::open(path)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return c;
	};
	defer io::close(f)!;
	const data = match (io::drain(f)) {
	case let d: []u8 =>
		yield d;
	case io::error =>
		return c;
	};
	defer free(data);
	match (strings::fromutf8(data)) {
	case let s: str =>
		parse(&c, s);
	case => void;
	};
	return c;
};

// The config text with `theme = name`: the existing line is replaced, or one is added at the end.
// Everything else (other settings, comments) stays as it was.
export fn with_theme(src: str, name: str) str = {
	let out: []u8 = [];
	let rest = src;
	let found = false;
	for (len(rest) > 0) {
		const (head, tail) = strings::cut(rest, "\n");
		rest = tail;
		const (k, _) = strings::cut(strings::trim(head), "=");
		if (!found && !strings::hasprefix(strings::trim(head), "#") && strings::trim(k) == "theme") {
			append(out, strings::toutf8("theme = ")...)!;
			append(out, strings::toutf8(name)...)!;
			found = true;
		} else {
			append(out, strings::toutf8(head)...)!;
		};
		if (len(rest) > 0 || strings::hassuffix(src, "\n")) {
			append(out, '\n')!;
		};
	};
	if (!found) {
		if (len(out) > 0 && out[len(out) - 1] != '\n') {
			append(out, '\n')!;
		};
		append(out, strings::toutf8("theme = ")...)!;
		append(out, strings::toutf8(name)...)!;
		append(out, '\n')!;
	};
	return strings::fromutf8_unsafe(out);
};

// Writes the chosen theme into the config file so it is used next time too.
export fn save_theme(name: str) bool = {
	const dir = config_dir();
	defer free(dir);
	if (len(dir) == 0) {
		return false;
	};
	const path = fmt::asprintf("{}/config", dir)!;
	defer free(path);
	let old: []u8 = [];
	match (os::open(path)) {
	case let f: io::file =>
		match (io::drain(f)) {
		case let d: []u8 =>
			old = d;
		case io::error => void;
		};
		io::close(f)!;
	case fs::error => void;
	};
	defer free(old);
	const text = match (strings::fromutf8(old)) {
	case let s: str =>
		yield s;
	case =>
		return false;
	};
	const next = with_theme(text, name);
	defer free(next);
	match (os::mkdir(dir, 0o755)) {
	case => void;
	};
	const f = match (os::create(path, 0o644, fs::flag::WRONLY | fs::flag::TRUNC)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return false;
	};
	defer io::close(f)!;
	match (io::write(f, strings::toutf8(next))) {
	case io::error =>
		return false;
	case size =>
		return true;
	};
};

export fn parse(c: *config, src: str) void = {
	let rest = src;
	let n = 0z;
	for (len(rest) > 0) {
		n += 1;
		const (head, tail) = strings::cut(rest, "\n");
		rest = tail;
		const line = strings::trim(head);
		if (len(line) == 0 || strings::hasprefix(line, "#")) {
			continue;
		};
		const (key, val) = strings::cut(line, "=");
		if (key == line) {
			problem(c, n, "expected key = value");
			continue;
		};
		if (!set(c, strings::trim(key), strings::trim(val))) {
			problem(c, n, "unknown key or bad value");
		};
	};
};

fn problem(c: *config, n: size, msg: str) void = {
	append(c.problems, fmt::asprintf("config line {}: {}", n, msg)!)!;
};

fn set(c: *config, key: str, val: str) bool = {
	if (strings::hasprefix(key, "lsp.")) {
		const lang = strings::sub(key, 4, strings::end);
		if (len(lang) == 0) {
			return false;
		};
		const cmd = if (val == "off" || val == "none") "" else val;
		append(c.servers, server { lang = strings::dup(lang)!, cmd = strings::dup(cmd)! })!;
		return true;
	};
	switch (key) {
	case "lsp" =>
		switch (val) {
		case "true", "yes", "on" =>
			c.lsp = true;
		case "false", "no", "off" =>
			c.lsp = false;
		case =>
			return false;
		};
	case "git" =>
		switch (val) {
		case "true", "yes", "on" =>
			c.git = true;
		case "false", "no", "off" =>
			c.git = false;
		case =>
			return false;
		};
	case "build" =>
		free(c.build);
		c.build = strings::dup(val)!;
	case "check" =>
		free(c.check);
		c.check = strings::dup(val)!;
	case "news" =>
		switch (val) {
		case "true", "yes", "on" =>
			c.news = true;
		case "false", "no", "off" =>
			c.news = false;
		case =>
			return false;
		};
	case "news_url" =>
		free(c.news_url);
		c.news_url = strings::dup(val)!;
	case "wrap" =>
		switch (val) {
		case "auto" =>
			c.wrap = 0;
		case "true", "yes", "on" =>
			c.wrap = 1;
		case "false", "no", "off" =>
			c.wrap = 2;
		case =>
			return false;
		};
	case "pet" =>
		switch (val) {
		case "true", "yes", "on" =>
			c.pet = true;
		case "false", "no", "off" =>
			c.pet = false;
		case =>
			return false;
		};
	case "minimap" =>
		switch (val) {
		case "true", "yes", "on" =>
			c.minimap = true;
		case "false", "no", "off" =>
			c.minimap = false;
		case =>
			return false;
		};
	case "git.blame" =>
		switch (val) {
		case "true", "yes", "on" =>
			c.git_blame = true;
		case "false", "no", "off" =>
			c.git_blame = false;
		case =>
			return false;
		};
	case "font" =>
		free(c.font);
		c.font = strings::dup(val)!;
	case "fallback_font" =>
		free(c.fallback_font);
		c.fallback_font = strings::dup(val)!;
	case "font_size" =>
		const v = match (strconv::stof64(val)) {
		case let v: f64 =>
			yield v;
		case =>
			return false;
		};
		if (v < 6.0 || v > 96.0) {
			return false;
		};
		c.font_size = v: f32;
	case "tab_width" =>
		const v = match (strconv::stoz(val)) {
		case let v: size =>
			yield v;
		case =>
			return false;
		};
		if (v < 1 || v > 16) {
			return false;
		};
		c.tab_width = v;
	case "indent" =>
		if (val == "auto") {
			c.indent = "";
		} else if (val == "tab") {
			c.indent = "\t";
		} else {
			const v = match (strconv::stoz(val)) {
			case let v: size =>
				yield v;
			case =>
				return false;
			};
			if (v < 1 || v >= len(SPACES)) {
				return false;
			};
			c.indent = SPACES[v];
		};
	case "opacity" =>
		const v = match (strconv::stoi(val)) {
		case let v: int =>
			yield v;
		case =>
			return false;
		};
		if (v < 20 || v > 100) {
			return false;
		};
		c.opacity = v;
	case "theme" =>
		// A theme is a file name, never a path.
		if (len(val) == 0 || strings::contains(val, "/") || strings::hasprefix(val, ".")) {
			return false;
		};
		free(c.theme);
		c.theme = strings::dup(val)!;
	case "restore_session" =>
		switch (val) {
		case "true", "yes", "on" =>
			c.restore_session = true;
		case "false", "no", "off" =>
			c.restore_session = false;
		case =>
			return false;
		};
	case =>
		return false;
	};
	return true;
};

@test fn parses_known_keys() void = {
	let c = new();
	defer finish(&c);
	parse(&c, "# comment\nfont = /x/y.ttf\ntab_width = 8\nindent = tab\nopacity=85\nrestore_session = off\nfont_size = 18.5\n");
	assert(c.font == "/x/y.ttf");
	assert(c.tab_width == 8);
	assert(c.indent == "\t");
	assert(c.opacity == 85);
	assert(!c.restore_session);
	assert(c.font_size == 18.5f32);
	assert(len(c.problems) == 0);
};

@test fn reports_bad_lines() void = {
	let c = new();
	defer finish(&c);
	parse(&c, "tab_width = 99\nnonsense\nindent = 3\nwho = what");
	assert(c.tab_width == 0);
	assert(c.indent == "   ");
	assert(len(c.problems) == 3);
	assert(c.problems[1] == "config line 2: expected key = value");
};

@test fn git_keys() void = {
	let c = new();
	defer finish(&c);
	assert(c.git && c.git_blame && c.minimap && c.pet);
	parse(&c, "git = off\ngit.blame = no\ngit.blame = maybe");
	assert(!c.git && !c.git_blame);
	assert(len(c.problems) == 1);
};

@test fn lsp_keys() void = {
	let c = new();
	defer finish(&c);
	parse(&c, "lsp = off\nlsp.python = pylsp --verbose\nlsp.c = off\nlsp. = x");
	assert(!c.lsp);
	assert(len(c.servers) == 2);
	assert(c.servers[0].lang == "python" && c.servers[0].cmd == "pylsp --verbose");
	assert(c.servers[1].cmd == "");
	assert(len(c.problems) == 1);
};

@test fn theme_names() void = {
	let c = new();
	defer finish(&c);
	assert(c.theme == "auto");
	parse(&c, "theme = nord\n");
	assert(c.theme == "nord");
	parse(&c, "theme = ../x\ntheme = .hidden\ntheme =");
	assert(c.theme == "nord");
	assert(len(c.problems) == 3);
};

@test fn theme_line_is_replaced_or_added() void = {
	const a = with_theme("font_size = 16\ntheme = auto\nopacity = 90\n", "nord");
	defer free(a);
	assert(a == "font_size = 16\ntheme = nord\nopacity = 90\n");
	const b = with_theme("# theme = x\nfont_size = 16", "dracula");
	defer free(b);
	assert(b == "# theme = x\nfont_size = 16\ntheme = dracula\n");
	const c = with_theme("", "light");
	defer free(c);
	assert(c == "theme = light\n");
};

@test fn build_commands_are_kept() void = {
	let c = new();
	defer finish(&c);
	assert(c.build == "" && c.check == "");
	parse(&c, "build = make all\ncheck = off\n");
	assert(c.build == "make all" && c.check == "off");
	assert(len(c.problems) == 0);
};
