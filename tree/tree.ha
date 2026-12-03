// tree: the project file tree.

use fmt;
use fs;
use io;
use os;
use sort;
use strings;

// Row cap, so huge directories (node_modules etc.) can't hang the editor.
def MAX_ENTRIES: size = 4000;
def MAX_DEPTH: size = 12;

export type entry = struct {
	name: str,
	path: str,
	depth: size,
	is_dir: bool,
	open: bool,
};

export type tree = struct {
	root: str,
	entries: []entry,
	// Paths of expanded folders.
	opened: []str,
};

// Builds the tree for directory root (the root is always expanded).
export fn new(root: str) tree = {
	let t = tree {
		root = strings::dup(trim_slash(root))!,
		entries = [],
		opened = [],
	};
	scan(&t);
	return t;
};

export fn finish(t: *tree) void = {
	clear(t);
	for (let i = 0z; i < len(t.opened); i += 1) {
		free(t.opened[i]);
	};
	free(t.opened);
	free(t.root);
};

fn trim_slash(p: str) str = {
	if (len(p) > 1 && strings::hassuffix(p, "/")) {
		return strings::trimsuffix(p, "/");
	};
	return p;
};

fn clear(t: *tree) void = {
	for (let i = 0z; i < len(t.entries); i += 1) {
		free(t.entries[i].name);
		free(t.entries[i].path);
	};
	delete(t.entries[..]);
};

fn is_open(t: *tree, path: str) bool = {
	for (let i = 0z; i < len(t.opened); i += 1) {
		if (t.opened[i] == path) {
			return true;
		};
	};
	return false;
};

// Folders first, then by name.
fn cmp_entry(a: const *opaque, b: const *opaque) int = {
	const x = a: *const entry;
	const y = b: *const entry;
	if (x.is_dir != y.is_dir) {
		if (x.is_dir) {
			return -1;
		};
		return 1;
	};
	return strings::compare(x.name, y.name);
};

export fn rescan(t: *tree) void = {
	clear(t);
	scan(t);
};

fn scan(t: *tree) void = {
	scan_dir(t, t.root, 0);
};

fn scan_dir(t: *tree, dir: str, depth: size) void = {
	const it = match (os::iter(dir)) {
	case let it: *fs::iterator =>
		yield it;
	case fs::error =>
		return;
	};
	defer fs::finish(it);

	let found: []entry = [];
	defer free(found);
	for (len(found) < MAX_ENTRIES) {
		let d = match (fs::next(it)) {
		case let d: fs::dirent =>
			yield d;
		case done =>
			break;
		case fs::error =>
			break;
		};
		// Hidden files (.git etc.) are skipped.
		if (strings::hasprefix(d.name, ".")) {
			continue;
		};
		const path = fmt::asprintf("{}/{}", dir, d.name)!;
		// not every filesystem fills in the type, dirent_type falls back to stat
		const kind = match (fs::dirent_type(it, &d)) {
		case let m: fs::mode =>
			yield m;
		case fs::error =>
			yield fs::mode::UNKNOWN;
		};
		let isdir = fs::isdir(kind);
		if (fs::islink(kind)) {
			match (os::stat(path)) {
			case let st: fs::filestat =>
				isdir = fs::isdir(st.mode);
			case fs::error => void;
			};
		};
		append(found, entry {
			name = strings::dup(d.name)!,
			path = path,
			depth = depth,
			is_dir = isdir,
			open = false,
		})!;
	};
	sort::sort(found, size(entry), &cmp_entry)!;

	for (let i = 0z; i < len(found); i += 1) {
		if (len(t.entries) >= MAX_ENTRIES) {
			free(found[i].name);
			free(found[i].path);
			continue;
		};
		let e = found[i];
		e.open = e.is_dir && is_open(t, e.path);
		append(t.entries, e)!;
		if (e.open && depth < MAX_DEPTH) {
			scan_dir(t, e.path, depth + 1);
		};
	};
};

// Expands or collapses the folder in row i.
export fn toggle(t: *tree, i: size) void = {
	if (i >= len(t.entries) || !t.entries[i].is_dir) {
		return;
	};
	const p = t.entries[i].path;
	for (let k = 0z; k < len(t.opened); k += 1) {
		if (t.opened[k] == p) {
			free(t.opened[k]);
			delete(t.opened[k]);
			rescan(t);
			return;
		};
	};
	append(t.opened, strings::dup(p)!)!;
	rescan(t);
};

export fn expand(t: *tree, path: str) void = {
	if (is_open(t, path)) {
		return;
	};
	append(t.opened, strings::dup(path)!)!;
	rescan(t);
};

// Row index with this path, or len(entries) if there is none.
export fn find(t: *tree, path: str) size = {
	for (let i = 0z; i < len(t.entries); i += 1) {
		if (t.entries[i].path == path) {
			return i;
		};
	};
	return len(t.entries);
};

@test fn scan_and_toggle() void = {
	const base = "/tmp/leveret-tree-test";
	if (os::exists(base)) {
		os::rmdirall(base)!;
	};
	os::mkdirs(fmt::asprintf("{}/b_dir/inner", base)!, 0o755: fs::mode)!;
	os::mkdirs(fmt::asprintf("{}/a_dir", base)!, 0o755: fs::mode)!;
	os::mkdirs(fmt::asprintf("{}/.hidden", base)!, 0o755: fs::mode)!;
	io::close(os::create(fmt::asprintf("{}/z.txt", base)!, 0o644: fs::mode)!)!;
	io::close(os::create(fmt::asprintf("{}/b_dir/x.ha", base)!, 0o644: fs::mode)!)!;

	let t = new(base);
	defer finish(&t);
	defer os::rmdirall(base)!;
	// Folders before files, alphabetical, hidden ones not visible.
	assert(len(t.entries) == 3);
	assert(t.entries[0].name == "a_dir" && t.entries[0].is_dir);
	assert(t.entries[1].name == "b_dir");
	assert(t.entries[2].name == "z.txt" && !t.entries[2].is_dir);

	toggle(&t, 1);
	assert(len(t.entries) == 5);
	assert(t.entries[1].open);
	assert(t.entries[2].name == "inner" && t.entries[2].depth == 1);
	assert(t.entries[3].name == "x.ha");
	toggle(&t, 1);
	assert(len(t.entries) == 3);
	// toggle on a file does nothing.
	toggle(&t, 2);
	assert(len(t.entries) == 3);
	assert(find(&t, fmt::asprintf("{}/z.txt", base)!) == 2);
	assert(find(&t, "/nope") == len(t.entries));
};
