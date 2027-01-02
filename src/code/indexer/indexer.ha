// Builds the code graph of a folder a little at a time, so the window never stops answering.
// No threads: the caller spends a few milliseconds on it between frames.

use fs;
use graph;
use os;
use sort;
use strings;
use syntax;

export def MAX_FILES: size = 4000;
export def MAX_FILE_BYTES: size = 400000;
def MAX_DEPTH: size = 8;
// symbols linked in one step
def LINK_SLICE: size = 32;

export type stage = enum u8 {
	WALK,
	// waiting for the source of wanted()
	PARSE,
	LINK,
	DONE,
};

export type entry = struct {
	path: str,
	depth: size,
};

export type job = struct {
	stage: stage,
	// still to look at, last first
	todo: []entry,
	files: []str,
	// open files that may lie outside the folder
	extra: []str,
	next: size,
	linker: graph::linker,
	g: graph::graph,
};

export fn supported(path: str) bool = {
	switch (syntax::name(syntax::detect(path))) {
	case "Hare", "Rust", "Go", "Python", "JavaScript", "TypeScript", "C", "C++", "Java", "Lua", "Shell" =>
		return true;
	case =>
		return false;
	};
};

fn skip_dir(name: str) bool = {
	switch (name) {
	case "node_modules", "target", "build", "dist", "vendor", "__pycache__", "out", "venv", "third_party" =>
		return true;
	case =>
		return strings::hasprefix(name, ".");
	};
};

// root may be "" when only the open files are wanted.
export fn new(root: str, extra: []str) job = {
	let j = job {
		stage = stage::WALK,
		todo = [],
		files = [],
		extra = [],
		next = 0,
		linker = graph::linker { table = [], stamp = [], next = 0 },
		g = graph::new(),
	};
	for (let p .. extra) {
		if (supported(p)) append(j.extra, strings::dup(p)!)!;
	};
	if (len(root) > 0) expand(&j, root, 0);
	return j;
};

// Everything but the graph, which the caller takes once the job is DONE.
export fn finish(j: *job) void = {
	for (let e .. j.todo) free(e.path);
	free(j.todo);
	for (let p .. j.files) free(p);
	free(j.files);
	for (let p .. j.extra) free(p);
	free(j.extra);
	graph::link_drop(&j.linker);
};

fn cmp_str(a: const *opaque, b: const *opaque) int = {
	const x = *(a: *str);
	const y = *(b: *str);
	return strings::compare(x, y);
};

// Puts the entries of a folder on the stack, so that they come off in name order.
fn expand(j: *job, dir: str, depth: size) void = {
	if (depth > MAX_DEPTH) return;
	const it = match (os::iter(dir)) {
	case let it: *fs::iterator => yield it;
	case fs::error => return;
	};
	defer fs::finish(it);
	let names: []str = [];
	defer {
		for (let n .. names) free(n);
		free(names);
	};
	for (true) {
		const d = match (fs::next(it)) {
		case let d: fs::dirent => yield d;
		case => break;
		};
		if (!skip_dir(d.name)) append(names, strings::dup(d.name)!)!;
	};
	sort::sort(names, size(str), &cmp_str)!;
	for (let i = len(names); i > 0; i -= 1) {
		append(j.todo, entry { path = strings::concat(dir, "/", names[i - 1])!, depth = depth })!;
	};
};

fn walk_done(j: *job) void = {
	for (let p .. j.extra) {
		let have = false;
		for (let q .. j.files) {
			if (q == p) have = true;
		};
		if (!have) append(j.files, strings::dup(p)!)!;
	};
	j.stage = stage::PARSE;
	if (len(j.files) == 0) link_begin(j);
};

fn link_begin(j: *job) void = {
	j.linker = graph::link_start(&j.g);
	j.stage = stage::LINK;
};

// One small piece of the work that needs nothing from the caller.
export fn step(j: *job) void = {
	switch (j.stage) {
	case stage::WALK =>
		if (len(j.todo) == 0 || len(j.files) >= MAX_FILES) {
			walk_done(j);
			return;
		};
		const e = j.todo[len(j.todo) - 1];
		delete(j.todo[len(j.todo) - 1]);
		match (os::stat(e.path)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode)) {
				expand(j, e.path, e.depth + 1);
			} else if (supported(e.path)) {
				append(j.files, e.path)!;
				return;
			};
		case fs::error => void;
		};
		free(e.path);
	case stage::LINK =>
		if (graph::link_step(&j.g, &j.linker, LINK_SLICE)) {
			j.stage = stage::DONE;
		};
	case stage::PARSE, stage::DONE => void;
	};
};

// The file to feed next, only in the PARSE stage.
export fn wanted(j: *job) str = j.files[j.next];

// Adds the source of wanted(); an empty or too large one is passed over.
export fn feed(j: *job, src: []u8) void = {
	if (len(src) > 0 && len(src) <= MAX_FILE_BYTES) {
		graph::add_file(&j.g, j.files[j.next], src);
	};
	j.next += 1;
	if (j.next >= len(j.files)) link_begin(j);
};

// Files read and files found, for a progress line.
export fn progress(j: *job) (size, size) = (j.next, len(j.files));
