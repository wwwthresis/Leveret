use fmt;
use fs;
use io;
use os;
use strings;

fn put(path: str, text: str) void = {
	const f = os::create(path, 0o644: fs::mode, fs::flag::WRONLY | fs::flag::TRUNC)!;
	defer io::close(f)!;
	io::write(f, strings::toutf8(text))!;
};

const GEOM: str = `// Distance between two points.
export fn dist(a: point, b: point) f64 = {
	return 0.0;
};

// A corner.
export type point = struct { x: f64, y: f64 };

export type shape = enum u8 { CIRCLE, SQUARE = 4, TRIANGLE };

export def ORIGIN: int = 0;

fn hidden() void = void;
`;

const MAIN: str = `use geom;
use geom::{dist};
use fmt;

type local_t = struct { n: int };

// Runs the thing.
fn run(count: int, flag: bool) void = {
	let total = 1;
	const s = geom::shape::SQUARE;
	total += count;
	geom::dist(a, b);
	helper();
};

fn helper() void = void;
`;

fn setup() str = {
	const base = "/tmp/leveret-intel-test";
	os::mkdirs(fmt::asprintf("{}/geom", base)!, 0o755: fs::mode)!;
	put(fmt::asprintf("{}/geom/geom.ha", base)!, GEOM);
	put(fmt::asprintf("{}/main.ha", base)!, MAIN);
	return base;
};

fn at(text: str, needle: str, extra: size) size = {
	const i = strings::index(text, needle) as size;
	return i + extra;
};

@test fn parses_declarations() void = {
	let f = parse("x.ha", strings::toutf8(strings::dup(GEOM)!));
	defer finish(&f);
	assert(len(f.decls) == 5);
	assert(f.decls[0].name == "dist" && f.decls[0].exported && f.decls[0].kind == FN);
	assert(f.decls[2].name == "shape" && len(f.decls[2].members) == 3);
	assert(f.decls[2].members[2].name == "TRIANGLE");
	assert(!f.decls[4].exported);
	let g = parse("y.ha", strings::toutf8(strings::dup(MAIN)!));
	defer finish(&g);
	assert(len(g.uses) == 3);
	assert(g.uses[0].alias == "geom" && g.uses[1].names[0] == "dist");
};

@test fn jumps_to_definitions() void = {
	const base = setup();
	defer os::rmdirall(base)!;
	let c = new(base);
	defer ctx_finish(&c);
	const path = fmt::asprintf("{}/main.ha", base)!;
	defer free(path);

	// qualified function in another module
	let h = lookup(&c, path, strings::toutf8(MAIN), at(MAIN, "geom::dist(a", 7)) as hit;
	assert(strings::hassuffix(h.path, "/geom/geom.ha"));
	assert(strings::hasprefix(h.text, "export fn dist(a: point, b: point) f64"));
	assert(strings::hassuffix(h.text, "Distance between two points."));
	hit_finish(h);

	// enum member through module::type::NAME
	h = lookup(&c, path, strings::toutf8(MAIN), at(MAIN, "shape::SQUARE", 8)) as hit;
	assert(h.text == "shape::SQUARE");
	hit_finish(h);

	// module name itself
	h = lookup(&c, path, strings::toutf8(MAIN), at(MAIN, "geom::dist(a", 1)) as hit;
	assert(h.text == "module geom");
	hit_finish(h);

	// function in the same file, and a local variable
	h = lookup(&c, path, strings::toutf8(MAIN), at(MAIN, "helper();", 2)) as hit;
	assert(strings::hasprefix(h.text, "fn helper() void"));
	hit_finish(h);
	h = lookup(&c, path, strings::toutf8(MAIN), at(MAIN, "+= count", 5)) as hit;
	assert(h.text == "count: int");
	hit_finish(h);
	h = lookup(&c, path, strings::toutf8(MAIN), at(MAIN, "total += ", 1)) as hit;
	assert(h.text == "let total = 1");
	hit_finish(h);

	// unqualified name brought in with use geom::{dist}
	const src = `use geom::{dist};
fn f() void = { dist(a, b); };`;
	h = lookup(&c, path, strings::toutf8(src), at(src, "dist(a", 1)) as hit;
	assert(strings::hassuffix(h.path, "/geom/geom.ha"));
	hit_finish(h);

	// nothing on a keyword or an unknown name
	assert(lookup(&c, path, strings::toutf8(MAIN), at(MAIN, "void = {", 1)) is void);
};

@test fn completes_names() void = {
	const base = setup();
	defer os::rmdirall(base)!;
	let c = new(base);
	defer ctx_finish(&c);
	const path = fmt::asprintf("{}/main.ha", base)!;
	defer free(path);

	const src = "use geom;\nfn f() void = { geom:: };";
	let v = complete(&c, path, strings::toutf8(src), at(src, "geom::", 6));
	let names: []str = [];
	defer free(names);
	for (let i .. v) append(names, i.label)!;
	let got_dist = false;
	let got_hidden = false;
	for (let n .. names) {
		if (n == "dist") got_dist = true;
		if (n == "hidden") got_hidden = true;
	};
	assert(got_dist && !got_hidden);
	items_finish(v);

	const src2 = "use geom;\nfn f() void = { geom::shape:: };";
	v = complete(&c, path, strings::toutf8(src2), at(src2, "shape::", 7));
	assert(len(v) == 3);
	items_finish(v);

	v = complete(&c, path, strings::toutf8(MAIN), at(MAIN, "helper();", 0));
	let locals = 0z;
	for (let i .. v) {
		if (i.label == "total" || i.label == "count" || i.label == "helper" || i.label == "geom") locals += 1;
	};
	assert(locals == 4);
	items_finish(v);
};
