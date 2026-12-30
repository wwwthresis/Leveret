// Indexes the project between frames and swaps the finished graph in.

use fmt;
use graph;
use indexer;
use os;
use paths;
use strings;

// time for indexing in one frame
def INDEX_BUDGET_NS: u64 = 8000000;
// work starts on its own only after the user pauses
def INDEX_IDLE_MS: u64 = 800;

// a file opened straight from the home folder must not pull in everything under it
fn too_wide(root: str) bool = {
	if (root == "/") return true;
	match (os::getenv("HOME")) {
	case let h: str => return root == h;
	case => return false;
	};
};

fn index_start(a: *app) void = {
	const gv = &a.gv;
	index_cancel(gv);
	let root = a.root;
	if (len(root) == 0 && len(cur(a).path) > 0) root = paths::dirname(cur(a).path);
	let extra: []str = [];
	defer free(extra);
	for (let i = 0z; i < len(a.docs); i += 1) {
		if (len(a.docs[i].path) > 0) append(extra, a.docs[i].path)!;
	};
	gv.job = alloc(indexer::new(root, extra))!;
	drop(gv.asked);
	gv.asked = strings::dup(root)!;
	gv.seen_gen = a.u.tree_gen;
};

fn index_cancel(gv: *gview) void = {
	match (gv.job) {
	case let j: *indexer::job =>
		graph::finish(&j.g);
		indexer::finish(j);
		free(j);
		gv.job = null;
	case null => void;
	};
};

// Once per frame. Returns how soon to be called again, 0 when there is nothing to do.
fn index_tick(a: *app) u32 = {
	const gv = &a.gv;
	const idle = sdl_get_ticks() - a.last_input;
	const j = match (gv.job) {
	case let j: *indexer::job => yield j;
	case null =>
		// until the graph has been seen it is kept fresh in the background
		if (gv.shown || len(a.root) == 0 || too_wide(a.root)) return 0;
		if (gv.asked == a.root && gv.seen_gen == a.u.tree_gen) return 0;
		if (idle < INDEX_IDLE_MS) return 200;
		index_start(a);
		return 1;
	};
	if (!gv.active && idle < 200) return 100;
	const t0 = sdl_get_ticks_ns();
	for (j.stage != indexer::stage::DONE && sdl_get_ticks_ns() - t0 < INDEX_BUDGET_NS) {
		if (j.stage != indexer::stage::PARSE) {
			indexer::step(j);
			continue;
		};
		match (source_of(a, indexer::wanted(j))) {
		case let src: []u8 =>
			indexer::feed(j, src);
			free(src);
		case void =>
			indexer::feed(j, []);
		};
	};
	if (j.stage != indexer::stage::DONE) return 1;
	// not under the user's hands
	if (gv.editing || gv.drag != drag_kind::NONE) return 100;
	index_apply(a);
	return 1;
};

fn index_apply(a: *app) void = {
	const gv = &a.gv;
	const t0 = sdl_get_ticks_ns();
	const j = match (gv.job) {
	case let j: *indexer::job => yield j;
	case null => return;
	};
	edit_close(a, true);
	// filters and layout choices survive a rebuild
	const keep_tests = gv.g.hide_tests;
	const keep_kinds = gv.g.kinds;
	const keep_folders = gv.g.by_folders;
	graph::finish(&gv.g);
	gv.g = j.g;
	indexer::finish(j);
	free(j);
	gv.job = null;
	gv.g.hide_tests = keep_tests;
	gv.g.kinds = keep_kinds;
	gv.g.by_folders = keep_folders;
	const (w, h) = if (gv.active) (gv.aw, gv.ah) else (a.earea.w, a.earea.h);
	if (h > 1.0f32) gv.g.aspect = 1.7f32 * w / h;
	gv.has_fsel = false;
	gv.has_sel = false;
	gv.has_hover = false;
	drop(gv.root);
	gv.root = strings::dup(gv.asked)!;

	// edits made while the files were being read
	if (!graph_sync(a)) build_cards(gv);
	graph::place_new(&gv.g);
	graph::refresh(&gv.g);
	graph::step_timed(&gv.g, 600, 150);
	gv.built = true;
	gv.autofit = true;
	graph_snap(gv);
	if (gv.active) {
		gv.shown = true;
		graph::reheat(&gv.g);
	};
	verify_reset(a);
	graph_debug_zoom(gv);
	if (gv.perf) {
		fmt::errorfln("graph: {} nodes swapped in, {} ms", len(gv.g.nodes),
			(sdl_get_ticks_ns() - t0) / 1000000)!;
	};
};

// a supported file was opened that the graph has never heard of
fn missing_docs(a: *app) bool = {
	for (let i = 0z; i < len(a.docs); i += 1) {
		const p = a.docs[i].path;
		if (len(p) > 0 && indexer::supported(p) && graph::find_file(&a.gv.g, p) is void) {
			return true;
		};
	};
	return false;
};
