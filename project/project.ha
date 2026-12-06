// project: walking a project folder for quick open and project-wide search.

use fs;
use io;
use os;
use search;
use sort;
use strings;

// Folders nobody wants in a file list: dependencies and build output.
fn skip_dir(name: str) bool = {
	switch (name) {
	case "node_modules", "target", "build", "dist", "vendor", "__pycache__", "out", "venv", "third_party" =>
		return true;
	case =>
		return strings::hasprefix(name, ".");
	};
};

fn cmp_str(a: const *opaque, b: const *opaque) int = {
	const x = *(a: *str);
	const y = *(b: *str);
	return strings::compare(x, y);
};

def MAX_DEPTH: size = 12;

// Paths of the files under root, relative to it ("src/main.ha"), sorted per folder, at most cap.
// Hidden entries and the usual dependency/build folders are skipped. The caller frees the list.
export fn files(root: str, cap: size) []str = {
	let out: []str = [];
	walk(root, "", 0, cap, &out);
	return out;
};

export fn free_list(list: []str) void = {
	for (let i = 0z; i < len(list); i += 1) {
		free(list[i]);
	};
	free(list);
};

fn walk(root: str, rel: str, depth: size, cap: size, out: *[]str) void = {
	if (depth > MAX_DEPTH || len(*out) >= cap) {
		return;
	};
	const dir = if (len(rel) == 0) strings::dup(root)! else strings::concat(root, "/", rel)!;
	defer free(dir);
	const it = match (os::iter(dir)) {
	case let it: *fs::iterator =>
		yield it;
	case fs::error =>
		return;
	};
	defer fs::finish(it);
	let names: []str = [];
	defer free_list(names);
	for (true) {
		const d = match (fs::next(it)) {
		case let d: fs::dirent =>
			yield d;
		case done =>
			break;
		case fs::error =>
			break;
		};
		if (strings::hasprefix(d.name, ".")) {
			continue;
		};
		append(names, strings::dup(d.name)!)!;
	};
	sort::sort(names, size(str), &cmp_str)!;
	for (let i = 0z; i < len(names); i += 1) {
		if (len(*out) >= cap) {
			return;
		};
		const r = if (len(rel) == 0) strings::dup(names[i])! else strings::concat(rel, "/", names[i])!;
		const full = strings::concat(root, "/", r)!;
		defer free(full);
		match (os::stat(full)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode)) {
				if (!skip_dir(names[i])) {
					walk(root, r, depth + 1, cap, out);
				};
				free(r);
			} else {
				let list = *out;
				append(list, r)!;
				*out = list;
			};
		case fs::error =>
			free(r);
		};
	};
};

// One line that matches a search.
export type hit = struct {
	// Relative to the project root.
	path: str,
	// 1-based.
	line: size,
	// The line, trimmed and cut short.
	text: str,
};

export fn free_hits(hits: []hit) void = {
	for (let i = 0z; i < len(hits); i += 1) {
		free(hits[i].path);
		free(hits[i].text);
	};
	free(hits);
};

// Files bigger than this are not searched.
def GREP_FILE_MAX: size = 1024 * 1024;
def SNIPPET: size = 160;

// Lines of the given files (paths relative to root) that contain needle; at most cap hits.
// Case is ignored unless the needle has capitals. Binary and huge files are skipped.
export fn grep(root: str, files: []str, needle: str, cap: size) []hit = {
	let out: []hit = [];
	const pat = strings::toutf8(needle);
	if (len(pat) == 0) {
		return out;
	};
	const nocase = search::ignore_case(pat);
	for (let i = 0z; i < len(files) && len(out) < cap; i += 1) {
		const full = strings::concat(root, "/", files[i])!;
		defer free(full);
		const data = match (read_small(full)) {
		case let d: []u8 =>
			yield d;
		case void =>
			continue;
		};
		defer free(data);
		let n = 1z;
		let at = 0z;
		for (at <= len(data) && len(out) < cap) {
			let end = at;
			for (end < len(data) && data[end] != 10) {
				end += 1;
			};
			const line = data[at..end];
			if (search::find_next(line, pat, 0, nocase) is size) {
				append(out, hit {
					path = strings::dup(files[i])!,
					line = n,
					text = snippet(line),
				})!;
			};
			at = end + 1;
			n += 1;
		};
	};
	return out;
};

// File contents, or void for unreadable, too big or binary files.
fn read_small(path: str) ([]u8 | void) = {
	const st = match (os::stat(path)) {
	case let st: fs::filestat =>
		yield st;
	case fs::error =>
		return void;
	};
	if (st.sz > GREP_FILE_MAX) {
		return void;
	};
	const f = match (os::open(path)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		return void;
	};
	defer io::close(f)!;
	const data = match (io::drain(f)) {
	case let d: []u8 =>
		yield d;
	case io::error =>
		return void;
	};
	for (let i = 0z; i < len(data) && i < 8000; i += 1) {
		if (data[i] == 0) {
			free(data);
			return void;
		};
	};
	return data;
};

// A trimmed copy of the line, cut on a character boundary.
fn snippet(line: []u8) str = {
	let from = 0z;
	for (from < len(line) && (line[from] == ' ' || line[from] == '\t')) {
		from += 1;
	};
	let to = len(line);
	for (to > from && (line[to - 1] == ' ' || line[to - 1] == '\t' || line[to - 1] == 13)) {
		to -= 1;
	};
	if (to - from > SNIPPET) {
		to = from + SNIPPET;
		for (to > from && (line[to] & 0xC0) == 0x80) {
			to -= 1;
		};
	};
	return strings::dup(strings::fromutf8_unsafe(line[from..to]))!;
};

@test fn lists_files_and_skips_noise() void = {
	const base = os::tryenv("TMPDIR", "/tmp");
	const root = strings::concat(base, "/leveret-project-test")!;
	defer free(root);
	match (os::rmdirall(root)) {
	case => void;
	};
	assert(!(os::mkdir(root, 0o755) is fs::error));
	defer os::rmdirall(root)!;
	const dirs: [_]str = ["src", "node_modules", ".git", "src/deep"];
	for (let d .. dirs) {
		const p = strings::concat(root, "/", d)!;
		defer free(p);
		assert(!(os::mkdir(p, 0o755) is fs::error));
	};
	const names: [_]str = ["b.txt", "a.txt", "src/main.ha", "src/deep/x.ha", "node_modules/y.js", ".git/config", ".hidden"];
	for (let n .. names) {
		const p = strings::concat(root, "/", n)!;
		defer free(p);
		const f = os::create(p, 0o644, fs::flag::WRONLY)!;
		io::close(f)!;
	};
	const list = files(root, 100);
	defer free_list(list);
	assert(len(list) == 4);
	assert(list[0] == "a.txt" && list[1] == "b.txt");
	assert(list[2] == "src/deep/x.ha" && list[3] == "src/main.ha");
	const few = files(root, 2);
	defer free_list(few);
	assert(len(few) == 2);
};

@test fn grep_finds_lines() void = {
	const base = os::tryenv("TMPDIR", "/tmp");
	const root = strings::concat(base, "/leveret-grep-test")!;
	defer free(root);
	match (os::rmdirall(root)) {
	case => void;
	};
	assert(!(os::mkdir(root, 0o755) is fs::error));
	defer os::rmdirall(root)!;
	const put: [_](str, str) = [
		("a.txt", "one\n  Needle here  \nthree needle\n"),
		("b.txt", "nothing\r\nNEEDLE\r\n"),
		("bin.dat", "needle\0needle"),
	];
	for (let (name, body) .. put) {
		const p = strings::concat(root, "/", name)!;
		defer free(p);
		const f = os::create(p, 0o644, fs::flag::WRONLY)!;
		io::write(f, strings::toutf8(body))!;
		io::close(f)!;
	};
	const list: [_]str = ["a.txt", "b.txt", "bin.dat", "missing.txt"];
	// lowercase query: case is ignored
	const hits = grep(root, list[..], "needle", 100);
	defer free_hits(hits);
	assert(len(hits) == 3);
	assert(hits[0].path == "a.txt" && hits[0].line == 2 && hits[0].text == "Needle here");
	assert(hits[1].line == 3);
	assert(hits[2].path == "b.txt" && hits[2].line == 2 && hits[2].text == "NEEDLE");
	// a capital makes it exact
	const exact = grep(root, list[..], "Needle", 100);
	defer free_hits(exact);
	assert(len(exact) == 1);
	const few = grep(root, list[..], "needle", 2);
	defer free_hits(few);
	assert(len(few) == 2);
};
