use config;
use fmt;
use fs;
use io;
use os;
use strconv;
use strings;

// What was open when the editor last closed.
export type entry = struct {
	path: str,
	// Zero-based line the cursor was on.
	line: size,
};

export type state = struct {
	root: str,
	active: size,
	files: []entry,
};

def MAX_RECENT: size = 12;

export fn finish(s: *state) void = {
	free(s.root);
	for (let i = 0z; i < len(s.files); i += 1) {
		free(s.files[i].path);
	};
	free(s.files);
};

// The last session, or an empty one when there is none.
export fn load() state = {
	let s = state { root = "", active = 0, files = [] };
	match (read_state("session")) {
	case let src: str =>
		defer free(src);
		parse(&s, src);
	case void => void;
	};
	return s;
};

// Format: "root\t<dir>", "active\t<n>" and one "file\t<line>\t<path>" per tab.
export fn parse(s: *state, src: str) void = {
	let rest = src;
	for (len(rest) > 0) {
		const (line, tail) = strings::cut(rest, "\n");
		rest = tail;
		const (kind, arg) = strings::cut(line, "\t");
		switch (kind) {
		case "root" =>
			free(s.root);
			s.root = strings::dup(arg)!;
		case "active" =>
			match (strconv::stoz(arg)) {
			case let n: size =>
				s.active = n;
			case => void;
			};
		case "file" =>
			const (num, path) = strings::cut(arg, "\t");
			const n = match (strconv::stoz(num)) {
			case let n: size =>
				yield n;
			case =>
				continue;
			};
			if (len(path) > 0) {
				append(s.files, entry { path = strings::dup(path)!, line = n })!;
			};
		case => void;
		};
	};
};

export fn render(root: str, files: []entry, active: size) str = {
	let out = fmt::asprintf("root\t{}\nactive\t{}\n", root, active)!;
	for (let i = 0z; i < len(files); i += 1) {
		const next = fmt::asprintf("{}file\t{}\t{}\n", out, files[i].line, files[i].path)!;
		free(out);
		out = next;
	};
	return out;
};

export fn save(root: str, files: []entry, active: size) void = {
	const text = render(root, files, active);
	defer free(text);
	write_state("session", text);
};

// Recently opened files and folders, newest first.
export fn recent_load() []str = {
	let list: []str = [];
	match (read_state("recent")) {
	case let src: str =>
		defer free(src);
		let rest = src;
		for (len(rest) > 0) {
			const (line, tail) = strings::cut(rest, "\n");
			rest = tail;
			if (len(line) > 0 && len(list) < MAX_RECENT) {
				append(list, strings::dup(line)!)!;
			};
		};
	case void => void;
	};
	return list;
};

// The version whose news the user has been shown ("" before the first run).
export fn news_seen() str = {
	match (read_state("news")) {
	case let src: str =>
		defer free(src);
		return strings::dup(strings::trim(src))!;
	case void =>
		return strings::dup("")!;
	};
};

export fn news_mark(version: str) void = write_state("news", version);

// Ids of the announcements already shown, one per line.
export fn feed_seen() str = {
	match (read_state("feed")) {
	case let src: str =>
		return src;
	case void =>
		return strings::dup("")!;
	};
};

export fn feed_save(log: str) void = write_state("feed", log);

// The last file that was fetched, so pinned entries are there offline too.
export fn feed_cache() (str | void) = read_state("feed.json");

export fn feed_cache_save(src: str) void = write_state("feed.json", src);

// Rolled back attempts, one file per project.
export fn graveyard(root: str) str = {
	const name = graveyard_name(root);
	defer free(name);
	match (read_state(name)) {
	case let src: str =>
		return src;
	case void =>
		return strings::dup("")!;
	};
};

export fn graveyard_save(root: str, text: str) void = {
	const name = graveyard_name(root);
	defer free(name);
	write_state(name, text);
};

fn graveyard_name(root: str) str = fmt::asprintf("graveyard-{:x}", fnv(root))!;

// FNV-1a: only has to spread paths apart
fn fnv(s: str) u64 = {
	let h = 0xcbf29ce484222325u64;
	const b = strings::toutf8(s);
	for (let i = 0z; i < len(b); i += 1) {
		h = (h ^ b[i]) * 0x100000001b3u64;
	};
	return h;
};

// Folders allowed to run build commands.
export fn trusted() str = {
	match (read_state("trusted")) {
	case let src: str =>
		return src;
	case void =>
		return strings::dup("")!;
	};
};

export fn trusted_save(list: str) void = write_state("trusted", list);

export fn recent_finish(list: *[]str) void = {
	for (let i = 0z; i < len(list); i += 1) {
		free(list[i]);
	};
	free(*list);
	*list = [];
};

// Moves path to the front of the list (adding it if needed).
export fn recent_add(list: *[]str, path: str) void = {
	let out: []str = [];
	append(out, strings::dup(path)!)!;
	for (let i = 0z; i < len(*list); i += 1) {
		const p = (*list)[i];
		if (p == path || len(out) >= MAX_RECENT) {
			free(p);
		} else {
			append(out, p)!;
		};
	};
	free(*list);
	*list = out;
};

export fn recent_save(list: []str) void = {
	let text = strings::dup("")!;
	for (let i = 0z; i < len(list); i += 1) {
		const next = strings::concat(text, list[i], "\n")!;
		free(text);
		text = next;
	};
	defer free(text);
	write_state("recent", text);
};

fn read_state(name: str) (str | void) = {
	const dir = config::state_dir();
	defer free(dir);
	if (len(dir) == 0) {
		return;
	};
	const path = fmt::asprintf("{}/{}", dir, name)!;
	defer free(path);
	const f = match (os::open(path)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return;
	};
	defer io::close(f)!;
	const data = match (io::drain(f)) {
	case let d: []u8 =>
		yield d;
	case io::error =>
		return;
	};
	match (strings::fromutf8(data)) {
	case let s: str =>
		const out = strings::dup(s)!;
		free(data);
		return out;
	case =>
		free(data);
		return;
	};
};

// Best effort: losing the session file is not worth bothering anyone about.
fn write_state(name: str, text: str) void = {
	const dir = config::state_dir();
	defer free(dir);
	if (len(dir) == 0) {
		return;
	};
	if (os::mkdirs(dir, 0o755) is fs::error) {
		return;
	};
	const path = fmt::asprintf("{}/{}", dir, name)!;
	defer free(path);
	const tmp = strings::concat(path, ".tmp")!;
	defer free(tmp);
	// a leftover (or a planted link) under the same name is removed, never written through
	os::remove(tmp): void;
	const f = match (os::create(tmp, 0o644: fs::mode, fs::flag::WRONLY | fs::flag::EXCL)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return;
	};
	const ok = io::writeall(f, strings::toutf8(text)) is size;
	io::close(f)!;
	if (ok) {
		os::rename(tmp, path): void;
	} else {
		os::remove(tmp): void;
	};
};

@test fn session_round_trip() void = {
	const files = [
		entry { path = "/a/b.ha", line = 12 },
		entry { path = "/a/c d.ha", line = 0 },
	];
	const text = render("/a", files, 1);
	defer free(text);
	let s = state { root = "", active = 0, files = [] };
	defer finish(&s);
	parse(&s, text);
	assert(s.root == "/a");
	assert(s.active == 1);
	assert(len(s.files) == 2);
	assert(s.files[0].line == 12 && s.files[1].path == "/a/c d.ha");
};

@test fn recent_list_moves_to_front() void = {
	let l: []str = [];
	defer recent_finish(&l);
	recent_add(&l, "/x");
	recent_add(&l, "/y");
	recent_add(&l, "/x");
	assert(len(l) == 2 && l[0] == "/x" && l[1] == "/y");
};

// ---- backups of unsaved work ----

// One file per document under <state>/backup, named after a hash of its path.
fn backup_path(path: str) str = {
	const dir = config::state_dir();
	defer free(dir);
	if (len(dir) == 0) {
		return "";
	};
	return fmt::asprintf("{}/backup/{:x}", dir, fnv(path))!;
};

export fn backup_write(path: str, data: []u8) void = {
	const bp = backup_path(path);
	defer free(bp);
	if (len(bp) == 0) {
		return;
	};
	const dir = paths_dirname(bp);
	if (os::mkdirs(dir, 0o755) is fs::error) {
		return;
	};
	const tmp = strings::concat(bp, ".tmp")!;
	defer free(tmp);
	const f = match (os::create(tmp, 0o600: fs::mode)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return;
	};
	const ok = io::writeall(f, data) is size;
	io::close(f)!;
	if (ok) {
		os::rename(tmp, bp): void;
	} else {
		os::remove(tmp): void;
	};
};

export fn backup_remove(path: str) void = {
	const bp = backup_path(path);
	defer free(bp);
	if (len(bp) > 0) {
		os::remove(bp): void;
	};
};

// The backup of path, if it is at least as new as the file (mtime in seconds).
export fn backup_read(path: str, file_mtime: i64) ([]u8 | void) = {
	const bp = backup_path(path);
	defer free(bp);
	if (len(bp) == 0) {
		return;
	};
	match (os::stat(bp)) {
	case let st: fs::filestat =>
		if (st.mtime.sec < file_mtime) {
			return;
		};
	case fs::error =>
		return;
	};
	const f = match (os::open(bp)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return;
	};
	defer io::close(f)!;
	match (io::drain(f)) {
	case let d: []u8 =>
		return d;
	case io::error =>
		return;
	};
};

// Directory part of a path made by backup_path (always has a slash).
fn paths_dirname(p: str) str = {
	const (dir, _) = strings::rcut(p, "/");
	return dir;
};
