// The announcements file: a small JSON the editor fetches at start.

use json;
use strings;

export type item = struct {
	id: str,
	title: str,
	body: str,
	// 0 info, 1 warning, 2 error
	level: u8,
	sticky: bool,
	// stays in the bell list until it is removed from the file
	pinned: bool,
};

export fn finish(items: []item) void = {
	for (let it .. items) {
		free(it.id);
		free(it.title);
		free(it.body);
	};
	free(items);
};

fn text(v: json::value, key: str) str = match (json::as_str(json::get(v, key))) {
case let s: str =>
	yield strings::dup(s)!;
case void =>
	yield strings::dup("")!;
};

fn flag(v: json::value, key: str) bool = match (json::get(v, key)) {
case let b: bool =>
	yield b;
case =>
	yield false;
};

// {"items": [{"id": "...", "title": "...", "body": "...", "level": 0, "sticky": true}]}
// Anything that does not fit is skipped, so a typo in the file never breaks the editor.
export fn parse(src: str) []item = {
	let out: []item = [];
	const doc = match (json::decode(src)) {
	case let v: json::value =>
		yield v;
	case json::error =>
		return out;
	};
	defer json::finish(doc);
	const list = match (json::as_array(json::get(doc, "items"))) {
	case let l: []json::value =>
		yield l;
	case void =>
		return out;
	};
	for (let v .. list) {
		const id = text(v, "id");
		const title = text(v, "title");
		if (len(id) == 0 || len(title) == 0) {
			free(id);
			free(title);
			continue;
		};
		const level = match (json::as_int(json::get(v, "level"))) {
		case let n: i64 =>
			yield if (n < 0) 0u8 else if (n > 2) 2u8 else n: u8;
		case void =>
			yield 0u8;
		};
		const sticky = flag(v, "sticky");
		append(out, item {
			id = id, title = title, body = text(v, "body"), level = level, sticky = sticky,
			pinned = flag(v, "pinned"),
		})!;
	};
	return out;
};

export fn seen(log: str, id: str) bool = {
	let rest = log;
	for (len(rest) > 0) {
		const (line, tail) = strings::cut(rest, "\n");
		if (line == id) {
			return true;
		};
		rest = tail;
	};
	return false;
};

def KEEP: size = 100;

// The log with id added; only the newest KEEP ids stay.
export fn remember(log: str, id: str) str = {
	let lines: []str = [];
	defer free(lines);
	let rest = log;
	for (len(rest) > 0) {
		const (line, tail) = strings::cut(rest, "\n");
		if (len(line) > 0) {
			append(lines, line)!;
		};
		rest = tail;
	};
	append(lines, id)!;
	const from = if (len(lines) > KEEP) len(lines) - KEEP else 0z;
	return strings::join("\n", lines[from..]...)!;
};

@test fn parse_items() void = {
	const items = parse(`{"items": [
		{"id": "a", "title": "Hello", "body": "text", "level": 1, "sticky": true, "pinned": true},
		{"id": "", "title": "no id"},
		{"id": "b", "title": "Bare"}
	]}`);
	defer finish(items);
	assert(len(items) == 2);
	assert(items[0].id == "a" && items[0].level == 1 && items[0].sticky && items[0].pinned);
	assert(items[1].body == "" && items[1].level == 0 && !items[1].sticky && !items[1].pinned);
};

@test fn parse_survives_garbage() void = {
	for (let src .. ["", "not json", "[]", `{"items": 3}`, `{"items": [1, "x", null]}`]) {
		const items = parse(src);
		assert(len(items) == 0);
		finish(items);
	};
};

@test fn seen_log_is_capped() void = {
	let log = strings::dup("")!;
	for (let i = 0z; i < 150; i += 1) {
		const id = strings::dup("x")!;
		defer free(id);
		const n = strings::concat(id, "-", if (i < 10) "00" else if (i < 100) "0" else "", itos(i))!;
		defer free(n);
		const next = remember(log, n);
		free(log);
		log = next;
	};
	defer free(log);
	assert(seen(log, "x-149"));
	assert(!seen(log, "x-000"));
	assert(!seen(log, "x-14"));
};

fn itos(n: size) str = {
	static let buf: [20]u8 = [0...];
	let i = len(buf);
	let v = n;
	for (true) {
		i -= 1;
		buf[i] = '0' + (v % 10): u8;
		v /= 10;
		if (v == 0) {
			break;
		};
	};
	return strings::fromutf8_unsafe(buf[i..]);
};
