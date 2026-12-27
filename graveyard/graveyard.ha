// graveyard: code that was tried and rolled back, and why it did not work.

use graph;
use sort;
use strconv;
use strings;

export def MAX_ATTEMPTS: size = 300;
export def MAX_CODE: size = 16 * 1024;
// A smaller rollback is just typing being fixed.
def MIN_LOST: size = 3;

export type attempt = struct {
	// Seconds since the epoch.
	at: i64,
	// Relative to the project root.
	path: str,
	// The function it belongs to.
	name: str,
	// One line, may be empty.
	reason: str,
	code: str,
};

// A function whose lines a rollback threw away.
export type lost = struct {
	name: str,
	code: str,
	lines: size,
};

export fn lost_finish(l: *lost) void = {
	free(l.name);
	free(l.code);
};

fn cmp_str(a: const *opaque, b: const *opaque) int =
	strings::compare(*(a: const *str), *(b: const *str));

// Sorted trimmed lines that say something; they borrow from text.
fn lines_of(text: []u8) []str = {
	let out: []str = [];
	let from = 0z;
	for (let i = 0z; i <= len(text); i += 1) {
		if (i < len(text) && text[i] != '\n') {
			continue;
		};
		const line = strings::trim(strings::fromutf8_unsafe(text[from..i]));
		from = i + 1;
		// a lone brace is in every version of everything
		if (len(line) > 1) {
			append(out, line)!;
		};
	};
	sort::sort(out, size(str), &cmp_str)!;
	return out;
};

// How many lines of before are missing from after.
fn missing(before: []u8, after: []u8) size = {
	const a = lines_of(before);
	defer free(a);
	const b = lines_of(after);
	defer free(b);
	let j = 0z;
	let n = 0z;
	for (let line .. a) {
		for (j < len(b) && strings::compare(b[j], line) < 0) {
			j += 1;
		};
		if (j < len(b) && b[j] == line) {
			j += 1;
		} else {
			n += 1;
		};
	};
	return n;
};

// The k-th function called name (0 is the first).
fn nth(g: *graph::graph, name: str, k: size) (size | void) = {
	let seen = 0z;
	for (let i = 0z; i < len(g.nodes); i += 1) {
		if (g.nodes[i].kind == graph::nkind::FN && g.nodes[i].name == name) {
			if (seen == k) {
				return i;
			};
			seen += 1;
		};
	};
};

fn ordinal(g: *graph::graph, i: size) size = {
	let k = 0z;
	for (let j = 0z; j < i; j += 1) {
		if (g.nodes[j].kind == graph::nkind::FN && g.nodes[j].name == g.nodes[i].name) {
			k += 1;
		};
	};
	return k;
};

// Cuts long code at a line break.
export fn clip(code: []u8) str = {
	let n = len(code);
	if (n > MAX_CODE) {
		n = MAX_CODE;
		for (n > 0 && code[n - 1] != '\n') {
			n -= 1;
		};
	};
	match (strings::fromutf8(code[..n])) {
	case let s: str =>
		return strings::dup(s)!;
	case =>
		return strings::dup("")!;
	};
};

// The function that lost the most lines going from before to after, or void when nothing much
// was thrown away. The path only picks the language.
export fn find_lost(path: str, before: []u8, after: []u8) (lost | void) = {
	let old = graph::new();
	defer graph::finish(&old);
	graph::add_file(&old, path, before);
	let new = graph::new();
	defer graph::finish(&new);
	graph::add_file(&new, path, after);

	let best = 0z;
	let best_n = MIN_LOST - 1;
	for (let i = 0z; i < len(old.nodes); i += 1) {
		if (old.nodes[i].kind != graph::nkind::FN) {
			continue;
		};
		const n = match (nth(&new, old.nodes[i].name, ordinal(&old, i))) {
		case let j: size =>
			yield missing(graph::node_text(&old, i), graph::node_text(&new, j));
		case void =>
			// gone altogether; a renamed one keeps its lines and does not count
			yield missing(graph::node_text(&old, i), after);
		};
		// an outer function contains the inner one, so ties go to the later, inner node
		if (n > best_n || (n == best_n && n >= MIN_LOST)) {
			best = i;
			best_n = n;
		};
	};
	if (best_n < MIN_LOST) {
		return;
	};
	return lost {
		name = strings::dup(old.nodes[best].name)!,
		code = clip(graph::node_text(&old, best)),
		lines = best_n,
	};
};

export fn attempt_finish(a: *attempt) void = {
	free(a.path);
	free(a.name);
	free(a.reason);
	free(a.code);
};

export fn finish(list: *[]attempt) void = {
	for (let i = 0z; i < len(list); i += 1) {
		attempt_finish(&list[i]);
	};
	free(*list);
	*list = [];
};

fn one_line(s: str) str = {
	const t = strings::dup(s)!;
	let b = strings::toutf8(t);
	for (let i = 0z; i < len(b); i += 1) {
		if (b[i] == '\n' || b[i] == '\r') {
			b[i] = ' ';
		};
	};
	return t;
};

// Puts a new attempt first; all strings are copied. The oldest ones fall off.
export fn add(list: *[]attempt, at: i64, path: str, name: str, reason: str, code: str) void = {
	let l = *list;
	insert(l[0], attempt {
		at = at,
		path = strings::dup(path)!,
		name = strings::dup(name)!,
		reason = one_line(reason),
		code = strings::dup(code)!,
	})!;
	for (len(l) > MAX_ATTEMPTS) {
		attempt_finish(&l[len(l) - 1]);
		delete(l[len(l) - 1]);
	};
	*list = l;
};

export fn remove(list: *[]attempt, i: size) void = {
	if (i >= len(list)) {
		return;
	};
	let l = *list;
	attempt_finish(&l[i]);
	delete(l[i]);
	*list = l;
};

export fn count(list: []attempt, path: str, name: str) size = {
	let n = 0z;
	for (let i = 0z; i < len(list); i += 1) {
		if (list[i].path == path && list[i].name == name) {
			n += 1;
		};
	};
	return n;
};

// Index of the k-th attempt on this function, newest first.
export fn pick(list: []attempt, path: str, name: str, k: size) (size | void) = {
	let seen = 0z;
	for (let i = 0z; i < len(list); i += 1) {
		if (list[i].path == path && list[i].name == name) {
			if (seen == k) {
				return i;
			};
			seen += 1;
		};
	};
};

// One record: "@ <time> <code bytes>", then path, name, reason and the code, each ending in a
// newline. The length is what lets the code hold anything.
export fn render(list: []attempt) str = {
	let out: []u8 = [];
	for (let i = 0z; i < len(list); i += 1) {
		const a = &list[i];
		append(out, strings::toutf8("@ ")...)!;
		append(out, strings::toutf8(strconv::i64tos(a.at))...)!;
		append(out, ' ')!;
		append(out, strings::toutf8(strconv::ztos(len(a.code)))...)!;
		append(out, '\n')!;
		const fields: [_]str = [a.path, a.name, a.reason, a.code];
		for (let f .. fields) {
			append(out, strings::toutf8(f)...)!;
			append(out, '\n')!;
		};
	};
	return strings::fromutf8_unsafe(out);
};

// Reads what render wrote; a damaged tail is dropped.
export fn parse(src: str) []attempt = {
	let out: []attempt = [];
	let rest = src;
	for (len(rest) > 0 && len(out) < MAX_ATTEMPTS) {
		const (head, tail) = strings::cut(rest, "\n");
		const (mark, nums) = strings::cut(head, " ");
		const (when, count) = strings::cut(nums, " ");
		if (mark != "@") {
			break;
		};
		const at = match (strconv::stoi64(when)) {
		case let n: i64 =>
			yield n;
		case =>
			break;
		};
		const n = match (strconv::stoz(count)) {
		case let n: size =>
			yield n;
		case =>
			break;
		};
		const (path, t1) = strings::cut(tail, "\n");
		const (name, t2) = strings::cut(t1, "\n");
		const (reason, t3) = strings::cut(t2, "\n");
		const bytes = strings::toutf8(t3);
		if (n >= len(bytes) || bytes[n] != '\n') {
			break;
		};
		const code = match (strings::fromutf8(bytes[..n])) {
		case let s: str =>
			yield s;
		case =>
			break;
		};
		append(out, attempt {
			at = at,
			path = strings::dup(path)!,
			name = strings::dup(name)!,
			reason = strings::dup(reason)!,
			code = strings::dup(code)!,
		})!;
		rest = strings::fromutf8_unsafe(bytes[n + 1..]);
	};
	return out;
};

const OLD_SRC = "fn save() int {\n\tlet a = 1\n\treturn a\n}\n\nfn other() {\n\tprint(1)\n}\n";
const NEW_SRC = "fn save() int {\n\tlet a = 1\n\tlet tmp = open(a)\n\twrite(tmp, a)\n\trename(tmp, a)\n\treturn a\n}\n\nfn other() {\n\tprint(1)\n}\n";

@test fn rollback_names_the_function() void = {
	let l = find_lost("m.rs", strings::toutf8(NEW_SRC), strings::toutf8(OLD_SRC)) as lost;
	defer lost_finish(&l);
	assert(l.name == "save" && l.lines == 3);
	assert(strings::contains(l.code, "rename(tmp, a)"));
};

@test fn small_or_no_rollback_is_ignored() void = {
	assert(find_lost("m.rs", strings::toutf8(OLD_SRC), strings::toutf8(NEW_SRC)) is void);
	assert(find_lost("m.rs", strings::toutf8(OLD_SRC), strings::toutf8(OLD_SRC)) is void);
};

@test fn removed_function_counts() void = {
	let l = find_lost("m.rs", strings::toutf8(NEW_SRC), strings::toutf8("fn other() {\n\tprint(1)\n}\n")) as lost;
	defer lost_finish(&l);
	assert(l.name == "save");
};

@test fn records_round_trip() void = {
	let list: []attempt = [];
	defer finish(&list);
	add(&list, 5, "src/a.rs", "save", "broke\nsaving", "fn save() {\n@ 1 2\n}");
	add(&list, 9, "src/a.rs", "save", "", "x");
	const text = render(list);
	defer free(text);
	let back = parse(text);
	defer finish(&back);
	assert(len(back) == 2 && back[0].at == 9 && back[0].code == "x");
	assert(back[1].reason == "broke saving" && back[1].code == "fn save() {\n@ 1 2\n}");
	assert(count(back, "src/a.rs", "save") == 2);
	assert(pick(back, "src/a.rs", "save", 1) as size == 1);
	remove(&back, 0);
	assert(len(back) == 1);
};

@test fn damaged_file_is_not_fatal() void = {
	let back = parse("@ 1 999\na\nb\nc\nshort\n");
	defer finish(&back);
	assert(len(back) == 0);
	let junk = parse("garbage");
	defer finish(&junk);
	assert(len(junk) == 0);
};
