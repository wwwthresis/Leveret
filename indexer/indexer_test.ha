use fs;
use graph;
use io;
use os;
use strings;

fn write(path: str, text: str) void = {
	const f = os::create(path, 0o644)!;
	io::writeall(f, strings::toutf8(text))!;
	io::close(f)!;
};

fn run(j: *job) size = {
	let steps = 0z;
	for (j.stage != stage::DONE; steps += 1) {
		if (j.stage != stage::PARSE) {
			step(j);
			continue;
		};
		const f = os::open(wanted(j))!;
		const src = io::drain(f)!;
		io::close(f)!;
		feed(j, src);
		free(src);
	};
	return steps;
};

@test fn walks_parses_links() void = {
	const root = "/tmp/leveret-indexer-test";
	os::mkdirs(strings::concat(root, "/sub")!, 0o755)!;
	os::mkdirs(strings::concat(root, "/target")!, 0o755)!;
	write(strings::concat(root, "/b.rs")!, "fn helper() {}\n");
	write(strings::concat(root, "/sub/a.rs")!, "fn start() {\n    helper();\n}\n");
	write(strings::concat(root, "/target/no.rs")!, "fn skipped() {}\n");
	write(strings::concat(root, "/notes.txt")!, "helper\n");

	const extra: [_]str = [];
	let j = new(root, extra);
	defer finish(&j);
	assert(run(&j) > 3);
	defer graph::finish(&j.g);
	assert(len(j.g.files) == 2);
	assert(len(j.g.nodes) == 2);
	assert(len(j.g.edges) == 1);
	// name order, folders in their place
	assert(strings::hassuffix(j.g.files[0].path, "b.rs"));
	os::rmdirall(root)!;
};

@test fn empty() void = {
	const extra: [_]str = [];
	let j = new("", extra);
	defer finish(&j);
	run(&j);
	defer graph::finish(&j.g);
	assert(len(j.g.nodes) == 0);
};
