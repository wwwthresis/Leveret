// Folders the user allowed to run build commands, one absolute path per line.

use strings;

def KEEP: size = 200;

export fn has(list: str, root: str) bool = {
	if (len(root) == 0) {
		return false;
	};
	let rest = list;
	for (len(rest) > 0) {
		const (line, tail) = strings::cut(rest, "\n");
		if (line == root) {
			return true;
		};
		rest = tail;
	};
	return false;
};

// The list with root added; the oldest entries drop out past KEEP.
export fn add(list: str, root: str) str = {
	let lines: []str = [];
	defer free(lines);
	let rest = list;
	for (len(rest) > 0) {
		const (line, tail) = strings::cut(rest, "\n");
		if (len(line) > 0 && line != root) {
			append(lines, line)!;
		};
		rest = tail;
	};
	append(lines, root)!;
	const from = if (len(lines) > KEEP) len(lines) - KEEP else 0z;
	return strings::join("\n", lines[from..]...)!;
};

@test fn has_matches_whole_lines() void = {
	assert(has("/a/b\n/c", "/c"));
	assert(has("/a/b\n/c", "/a/b"));
	assert(!has("/a/b\n/c", "/a"));
	assert(!has("/a/b", "/a/b/sub"));
	assert(!has("", "/a"));
	assert(!has("/a", ""));
};

@test fn add_keeps_one_copy() void = {
	const one = add("", "/a");
	defer free(one);
	const two = add(one, "/b");
	defer free(two);
	const again = add(two, "/a");
	defer free(again);
	assert(again == "/b\n/a");
};
