use fmt;
use fs;
use io;
use os;
use os::exec;
use strings;

export type result = struct {
	out: []u8,
	ok: bool,
};

let counter: u32 = 0;

fn tmpdir() str = match (os::getenv("TMPDIR")) {
case let s: str => yield if (len(s) > 0) s else "/tmp";
case void => yield "/tmp";
};

// Writes data to a fresh file in the temp directory and returns its path (caller frees),
// for commands that want a file where a pipe would risk blocking.
fn stash(data: []u8) (str | void) = {
	for (let tries = 0z; tries < 8; tries += 1) {
		counter += 1;
		const path = fmt::asprintf("{}/leveret-git-{}-{}", tmpdir(), exec::self(): int, counter)!;
		match (os::create(path, 0o600, fs::flag::WRONLY | fs::flag::EXCL)) {
		case let f: io::file =>
			const wrote = match (io::writeall(f, data)) {
			case size => yield true;
			case io::error => yield false;
			};
			io::close(f)!;
			if (wrote) {
				return path;
			};
			os::remove(path)!;
			free(path);
			return;
		case =>
			free(path);
		};
	};
};

// Runs `git args…` in dir and collects stdout. With keep_err the messages git prints on
// stderr are mixed in, which is what you want for an error to show; without it they
// are dropped so warnings can't end up in parsed output.
fn run(dir: str, args: []str, keep_err: bool) result = {
	let argv: []str = [];
	defer free(argv);
	// status and friends must not fight the user's own git for index.lock
	append(argv, "--no-optional-locks")!;
	append(argv, args...)!;
	let cmd = match (exec::cmd("git", argv...)) {
	case let c: exec::command => yield c;
	case => return result { out = [], ok = false };
	};
	match (exec::setenv(&cmd, "LC_ALL", "C")) {
	case => void;
	};
	match (exec::setenv(&cmd, "GIT_TERMINAL_PROMPT", "0")) {
	case => void;
	};
	if (len(dir) > 0) {
		exec::chdir(&cmd, dir);
	};
	const (rd, wr) = exec::pipe();
	exec::addfile(&cmd, os::stdin_file, exec::nullfd)!;
	exec::addfile(&cmd, os::stdout_file, wr)!;
	if (keep_err) {
		exec::addfile(&cmd, os::stderr_file, wr)!;
	} else {
		exec::addfile(&cmd, os::stderr_file, exec::nullfd)!;
	};
	let proc = match (exec::start(&cmd)) {
	case let p: exec::process => yield p;
	case =>
		io::close(rd)!;
		io::close(wr)!;
		return result { out = [], ok = false };
	};
	io::close(wr)!;
	const out = match (io::drain(rd)) {
	case let b: []u8 => yield b;
	case => yield []: []u8;
	};
	io::close(rd)!;
	let ok = false;
	match (exec::wait(&proc)) {
	case let st: exec::status =>
		match (exec::check(&st)) {
		case void => ok = true;
		case => void;
		};
	case => void;
	};
	return result { out = out, ok = ok };
};

// Splits output into lines (the final newline does not start an empty one). Borrows from out.
fn split_lines(out: []u8) []str = {
	let res: []str = [];
	let at = 0z;
	for (at < len(out)) {
		let end = at;
		for (end < len(out) && out[end] != '\n') {
			end += 1;
		};
		append(res, strings::fromutf8_unsafe(out[at..end]))!;
		at = end + 1;
	};
	return res;
};
