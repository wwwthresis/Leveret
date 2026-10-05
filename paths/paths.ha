// paths: parsing of paths the user types into dialogs.

use os;
use strings;

// Parent directory: "/a/b/c.txt" -> "/a/b", "/a" -> "/", "c.txt" -> ".".
export fn dirname(p: str) str = {
	const t = trim_end(p);
	const b = strings::toutf8(t);
	let i = len(b);
	for (i > 0 && b[i - 1] != 47) {
		i -= 1;
	};
	if (i == 0) {
		return ".";
	};
	if (i == 1) {
		return "/";
	};
	return strings::fromutf8_unsafe(b[..i - 1]);
};

// The last part of a path: "/a/b/c.txt" -> "c.txt".
export fn basename(p: str) str = {
	const t = trim_end(p);
	const b = strings::toutf8(t);
	let i = len(b);
	for (i > 0 && b[i - 1] != 47) {
		i -= 1;
	};
	return strings::fromutf8_unsafe(b[i..]);
};

fn trim_end(p: str) str = {
	let t = p;
	for (len(t) > 1 && strings::hassuffix(t, "/")) {
		t = strings::trimsuffix(t, "/");
	};
	return t;
};

// Extension without the dot: "a/b.ha" -> "ha", "Makefile" -> "".
export fn extension(p: str) str = {
	const name = basename(p);
	const (_, ext) = strings::rcut(name, ".");
	if (ext == name) {
		return "";
	};
	return ext;
};

// Turns user input into a full path (the string is allocated, release it with free).
export fn resolve(base: str, input: str) str = {
	const s = strings::trim(input);
	if (s == "~" || strings::hasprefix(s, "~/")) {
		const home = match (os::getenv("HOME")) {
		case let h: str =>
			yield h;
		case void =>
			yield "";
		};
		return strings::concat(trim_end(home), strings::trimprefix(s, "~"))!;
	};
	if (strings::hasprefix(s, "/")) {
		return strings::dup(s)!;
	};
	let root = base;
	if (len(root) == 0) {
		root = os::getcwd();
	};
	return strings::concat(trim_end(root), "/", s)!;
};

@test fn names() void = {
	assert(dirname("/a/b/c.txt") == "/a/b");
	assert(dirname("/a") == "/");
	assert(dirname("c.txt") == ".");
	assert(dirname("/a/b/") == "/a");
	assert(basename("/a/b/c.txt") == "c.txt");
	assert(basename("/a/b/") == "b");
	assert(extension("/x/main.ha") == "ha");
	assert(extension("/x/Makefile") == "");
	assert(extension("/x/.hidden") == "hidden");
};

@test fn resolving() void = {
	const a = resolve("/proj", "src/m.ha");
	defer free(a);
	assert(a == "/proj/src/m.ha");
	const b = resolve("/proj/", "  /etc/x ");
	defer free(b);
	assert(b == "/etc/x");
	const c = resolve("/proj/", "n.ha");
	defer free(c);
	assert(c == "/proj/n.ha");
};
