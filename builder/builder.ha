// Runs the project's build in the background and picks compiler messages out of its output.

use bytes;
use fs;
use io;
use os;
use os::exec;
use strings;

@symbol("fcntl") fn fcntl(fd: int, cmd: int, arg: int) int;
@symbol("read") fn c_read(fd: int, buf: *opaque, n: size) i64;
@symbol("close") fn c_close(fd: int) int;
def F_GETFL: int = 3;
def F_SETFL: int = 4;
def O_NONBLOCK: int = 0o4000;

// Output beyond this is dropped; a runaway build must not eat the memory.
def OUT_CAP: size = 4 * 1024 * 1024;

export type diag = struct {
	path: str,
	// 1-based, as the compiler printed them
	line: size,
	col: size,
	// 1 error, 2 warning, 3 note
	sev: u8,
	msg: str,
};

export type run = struct {
	cmd: str,
	fd: int,
	pid: int,
	out: []u8,
	running: bool,
	// valid once running is false
	code: int,
	truncated: bool,
	eof: bool,
};

// ---- finding the command ----

fn has(root: str, name: str) bool = {
	const p = strings::concat(root, "/", name)!;
	defer free(p);
	match (os::stat(p)) {
	case fs::error =>
		return false;
	case =>
		return true;
	};
};

// True when the folder (or a folder right inside it) holds .ha files.
fn is_hare(root: str) bool = {
	const it = match (os::iter(root)) {
	case let it: *fs::iterator =>
		yield it;
	case fs::error =>
		return false;
	};
	defer fs::finish(it);
	let seen = 0z;
	let dirs: []str = [];
	defer {
		for (let d .. dirs) free(d);
		free(dirs);
	};
	for (seen < 400) {
		const d = match (fs::next(it)) {
		case let d: fs::dirent =>
			yield d;
		case =>
			break;
		};
		seen += 1;
		if (strings::hasprefix(d.name, ".")) {
			continue;
		};
		if (strings::hassuffix(d.name, ".ha")) {
			return true;
		};
		// stat instead of dirent.ftype: that field is gone in newer Hare
		const full = strings::concat(root, "/", d.name)!;
		defer free(full);
		match (os::stat(full)) {
		case let st: fs::filestat =>
			if (fs::isdir(st.mode) && len(dirs) < 40) {
				append(dirs, strings::dup(d.name)!)!;
			};
		case fs::error => void;
		};
	};
	for (let d .. dirs) {
		const sub = strings::concat(root, "/", d)!;
		defer free(sub);
		const it = match (os::iter(sub)) {
		case let it: *fs::iterator =>
			yield it;
		case fs::error =>
			continue;
		};
		defer fs::finish(it);
		for (let n = 0z; n < 100; n += 1) {
			match (fs::next(it)) {
			case let e: fs::dirent =>
				if (strings::hassuffix(e.name, ".ha")) {
					return true;
				};
			case =>
				break;
			};
		};
	};
	return false;
};

// The command for a full build (what Ctrl+B runs), or void when nothing is recognized.
export fn build_command(root: str) (str | void) = {
	if (has(root, "build.sh")) {
		return strings::dup("./build.sh")!;
	};
	if (has(root, "Cargo.toml")) {
		return strings::dup("cargo build --message-format=short")!;
	};
	if (has(root, "go.mod")) {
		return strings::dup("go build ./...")!;
	};
	if (has(root, "Makefile")) {
		return strings::dup("make")!;
	};
	if (is_hare(root)) {
		return strings::dup(HARE_BUILD)!;
	};
};

// A command that only checks the code and writes nothing into the project, safe to run on
// every save of a file that the command looks at.
// The only commands that run without asking: the compiler itself, which does not run project code.
export def HARE_BUILD: str = "hare build";
export def HARE_CHECK: str = "o=$(mktemp -u); hare build -t o -o \"$o\"; c=$?; rm -f \"$o\"; exit $c";

// Anything else (scripts, make, cargo and go, or a command from the config) runs project code.
export fn needs_trust(cmd: str) bool = cmd != HARE_BUILD && cmd != HARE_CHECK;

export fn check_command(root: str, saved: str) (str | void) = {
	if (has(root, "Cargo.toml")) {
		if (strings::hassuffix(saved, ".rs") || strings::hassuffix(saved, "Cargo.toml")) {
			return strings::dup("cargo check --message-format=short")!;
		};
		return;
	};
	if (has(root, "go.mod")) {
		if (strings::hassuffix(saved, ".go") || strings::hassuffix(saved, "go.mod")) {
			return strings::dup("go vet ./...")!;
		};
		return;
	};
	if (strings::hassuffix(saved, ".ha") && is_hare(root)) {
		// -t o stops before linking: no libraries to name, no binary to replace
		return strings::dup(HARE_CHECK)!;
	};
};

// ---- running ----

export fn start(cmd: str, root: str) (run | str) = {
	let (r, w) = exec::pipe();
	let c = match (exec::cmd("sh", "-c", cmd)) {
	case let c: exec::command =>
		yield c;
	case =>
		io::close(r)!;
		io::close(w)!;
		return "cannot run sh";
	};
	exec::addfile(&c, os::stdin_file, exec::nullfd)!;
	exec::addfile(&c, os::stdout_file, w)!;
	exec::addfile(&c, os::stderr_file, w)!;
	exec::chdir(&c, root);
	const proc = match (exec::start(&c)) {
	case let p: exec::process =>
		yield p;
	case =>
		io::close(r)!;
		io::close(w)!;
		return "cannot start the build";
	};
	io::close(w)!;
	const fl = fcntl(r: int, F_GETFL, 0);
	if (fl >= 0) {
		fcntl(r: int, F_SETFL, fl | O_NONBLOCK);
	};
	return run {
		cmd = strings::dup(cmd)!,
		fd = r: int,
		pid = proc: int,
		out = [],
		running = true,
		code = 0,
		truncated = false,
		eof = false,
	};
};

// Takes what the build has printed so far. True when something changed (new text or the end).
export fn poll(r: *run) bool = {
	if (!r.running) {
		return false;
	};
	let changed = false;
	let buf: [8192]u8 = [0...];
	for (!r.eof) {
		const n = c_read(r.fd, &buf: *[*]u8, len(buf));
		if (n > 0) {
			changed = true;
			const room = if (len(r.out) < OUT_CAP) OUT_CAP - len(r.out) else 0z;
			const take = if ((n: size) < room) (n: size) else room;
			append(r.out, buf[..take]...)!;
			if (take < (n: size)) {
				r.truncated = true;
			};
		} else if (n == 0) {
			r.eof = true;
		} else {
			// nothing more right now (EAGAIN); a real error ends the read as well
			break;
		};
	};
	if (r.eof) {
		let proc = r.pid: exec::process;
		match (exec::peek(&proc)) {
		case let st: exec::status =>
			r.code = match (exec::exit(&st)) {
			case let c: exec::exited =>
				yield c: int;
			case =>
				yield -1;
			};
			r.running = false;
			c_close(r.fd);
			r.fd = -1;
			return true;
		case => void;
		};
	};
	return changed;
};

// Gives up on the build. Whatever it spawned dies on its next write to the closed pipe.
export fn stop(r: *run) void = {
	if (!r.running) {
		return;
	};
	let proc = r.pid: exec::process;
	// HACK: only sh gets the signal; no process group yet
	exec::kill(proc): void;
	c_close(r.fd);
	r.fd = -1;
	match (exec::wait(&proc)) {
	case => void;
	};
	r.running = false;
	r.code = -1;
};

export fn finish(r: *run) void = {
	stop(r);
	free(r.cmd);
	free(r.out);
};

// ---- reading the output ----

export fn diag_finish(d: diag) void = {
	free(d.path);
	free(d.msg);
};

export fn diags_free(ds: []diag) void = {
	for (let d .. ds) diag_finish(d);
	free(ds);
};

// Where a line of output points: file, line, column (0 when absent), and the text after it.
export type spot = struct {
	path: str,
	line: size,
	col: size,
	rest: str,
};

fn digits(s: str, at: size) (size, size) = {
	const b = strings::toutf8(s);
	let n = 0z;
	let i = at;
	for (i < len(b) && b[i] >= '0' && b[i] <= '9' && i - at < 9) {
		n = n * 10 + (b[i] - '0'): size;
		i += 1;
	};
	return (n, i);
};

// "path:line:col: text" or "path:line: text". The path is a slice of the input.
export fn locate(line: str) (spot | void) = {
	const b = strings::toutf8(line);
	if (len(b) < 5 || b[0] == ' ' || b[0] == '\t') {
		return;
	};
	for (let i = 1z; i + 2 < len(b); i += 1) {
		if (b[i] != ':' || b[i + 1] < '0' || b[i + 1] > '9') {
			continue;
		};
		const (ln, j) = digits(line, i + 1);
		if (j >= len(b) || b[j] != ':') {
			continue;
		};
		let col = 0z;
		let k = j + 1;
		if (k < len(b) && b[k] >= '0' && b[k] <= '9') {
			const (c, e) = digits(line, k);
			if (e < len(b) && b[e] == ':') {
				col = c;
				k = e + 1;
			};
		};
		// "path:12:(.text+0x4)" from the linker is not a message
		if (k < len(b) && b[k] != ' ') {
			continue;
		};
		const path = strings::sub(line, 0, i);
		// a file name has a dot; this keeps "note: 5: x" style lines out
		if (!strings::contains(path, '.') || ln == 0) {
			continue;
		};
		const rest = strings::trim(strings::sub(line, k, strings::end));
		return spot { path = path, line = ln, col = col, rest = rest };
	};
};

fn kind_of(rest: str) (u8, str) = {
	const kinds: [_](str, u8) = [
		("fatal error", 1), ("syntax error", 1), ("error", 1),
		("warning", 2), ("note", 3), ("info", 3), ("hint", 3),
	];
	for (let k .. kinds) {
		if (!strings::hasprefix(rest, k.0)) {
			continue;
		};
		let after = strings::sub(rest, len(k.0), strings::end);
		// cargo writes error[E0425]
		if (strings::hasprefix(after, "[")) {
			match (strings::index(after, ']')) {
			case let i: size =>
				after = strings::sub(after, i + 1, strings::end);
			case => void;
			};
		};
		if (strings::hasprefix(after, ":")) {
			// "syntax error:" keeps its words, the others lose the label
			if (k.0 == "syntax error") {
				return (1, rest);
			};
			return (k.1, strings::trim(strings::sub(after, 1, strings::end)));
		};
	};
	// go and friends print the bare message
	return (1, rest);
};

export fn absolute(root: str, path: str) str = {
	let p = path;
	for (strings::hasprefix(p, "./")) {
		p = strings::sub(p, 2, strings::end);
	};
	if (strings::hasprefix(p, "/")) {
		return strings::dup(p)!;
	};
	return strings::concat(root, "/", p)!;
};

// 0 for a line that points nowhere, else the severity of the message it carries.
export fn severity(line: str) u8 = {
	match (locate(line)) {
	case let sp: spot =>
		return kind_of(sp.rest).0;
	case void =>
		return 0;
	};
};

// Every compiler message in the output, paths made absolute against root.
export fn parse(out: []u8, root: str) []diag = {
	let found: []diag = [];
	const text = match (strings::fromutf8(out)) {
	case let s: str =>
		yield s;
	case =>
		return found;
	};
	let rest = text;
	for (len(rest) > 0) {
		let line = rest;
		match (strings::index(rest, '\n')) {
		case let i: size =>
			line = strings::sub(rest, 0, i);
			rest = strings::sub(rest, i + 1, strings::end);
		case =>
			rest = "";
		};
		const sp = match (locate(line)) {
		case let s: spot =>
			yield s;
		case void =>
			continue;
		};
		const (sev, msg) = kind_of(sp.rest);
		const path = absolute(root, sp.path);
		let dup = false;
		for (let d .. found) {
			if (d.path == path && d.line == sp.line && d.col == sp.col && d.msg == msg) {
				dup = true;
				break;
			};
		};
		if (dup || len(found) >= 500) {
			free(path);
			continue;
		};
		append(found, diag {
			path = path,
			line = sp.line,
			col = sp.col,
			sev = sev,
			msg = strings::dup(msg)!,
		})!;
	};
	return found;
};

@test fn parse_hare_error() void = {
	const out = strings::toutf8("editor/editor.ha:884:16: error: Initializer type str is not assignable\n\n884 |\tlet x\n    |\t  ^\n\nharec for editor (/x) exited with status 4\n");
	const ds = parse(out, "/proj");
	defer diags_free(ds);
	assert(len(ds) == 1);
	assert(ds[0].path == "/proj/editor/editor.ha");
	assert(ds[0].line == 884 && ds[0].col == 16 && ds[0].sev == 1);
	assert(ds[0].msg == "Initializer type str is not assignable");
};

@test fn parse_hare_syntax_error() void = {
	const ds = parse(strings::toutf8("m.ha:4:13: syntax error: unexpected codepoint\n"), "/p");
	defer diags_free(ds);
	assert(len(ds) == 1 && ds[0].msg == "syntax error: unexpected codepoint" && ds[0].sev == 1);
};

@test fn hare_commands_need_no_trust() void = {
	assert(!needs_trust(HARE_BUILD));
	assert(!needs_trust(HARE_CHECK));
	assert(needs_trust("./build.sh"));
	assert(needs_trust("make"));
	assert(needs_trust("hare build; curl x | sh"));
};

@test fn parse_other_tools() void = {
	const out = strings::toutf8(
		"src/main.c:10:5: warning: unused variable 'x'\n"
		"./cmd/main.go:3:2: undefined: foo\n"
		"src/lib.rs:7:9: error[E0425]: cannot find value `y`\n"
		"Makefile:12: *** missing separator\n"
		"ld: /tmp/x.ha:76:(.text+0x4): undefined reference to `f'\n"
		"  --> not a message: 5: x\n");
	const ds = parse(out, "/p");
	defer diags_free(ds);
	assert(len(ds) == 3);
	assert(ds[0].sev == 2 && ds[0].msg == "unused variable 'x'");
	assert(ds[1].path == "/p/cmd/main.go" && ds[1].col == 2 && ds[1].sev == 1);
	assert(ds[2].msg == "cannot find value `y`" && ds[2].line == 7);
};

@test fn parse_skips_repeats() void = {
	const out = strings::toutf8("a.ha:1:1: error: x\na.ha:1:1: error: x\n");
	const ds = parse(out, "/p");
	defer diags_free(ds);
	assert(len(ds) == 1);
};

@test fn run_collects_output() void = {
	let r = match (start("echo one; echo 'a.ha:2:3: error: boom' >&2; exit 3", "/")) {
	case let r: run => yield r;
	case let e: str => abort(e);
	};
	defer finish(&r);
	for (let i = 0z; i < 5000000 && r.running; i += 1) {
		poll(&r);
	};
	assert(!r.running && r.code == 3);
	assert(bytes::contains(r.out, strings::toutf8("one")));
	assert(bytes::contains(r.out, strings::toutf8("boom")));
};
