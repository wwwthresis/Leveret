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
	// `lsp.<language> = command` overrides; an empty command switches that language off.
	servers: []server,
	// Lines that couldn't be understood, for the caller to report.
	problems: []str,
};

export type server = struct { lang: str, cmd: str };

const SPACES: [_]str = ["", " ", "  ", "   ", "    ", "     ", "      ", "       ", "        "];

export fn new() config = config {
	font = "",
	font_size = 0.0,
	tab_width = 0,
	indent = "",
	opacity = -1,
	restore_session = true,
	theme = strings::dup("auto")!,
	lsp = true,
	git = true,
	git_blame = true,
	servers = [],
	problems = [],
};

export fn finish(c: *config) void = {
	free(c.font);
	free(c.theme);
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
	assert(c.git && c.git_blame);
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
