// project: walking a project folder for quick open and project-wide search.

use fs;
use io;
use os;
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
