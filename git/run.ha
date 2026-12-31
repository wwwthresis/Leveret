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

// Passphrase for signing, kept only in memory, and the script that hands it to ssh-keygen.
let secret: []u8 = [];
let helper: str = "";

// Remembers the passphrase of the signing key for later commands. The script contains no
// secret: it echoes an environment variable that only the child process gets.
export fn set_passphrase(pass: str) bool = {
	forget_passphrase();
	counter += 1;
	const path = fmt::asprintf("{}/leveret-askpass-{}-{}", tmpdir(), exec::self(): int, counter)!;
	match (os::create(path, 0o700, fs::flag::WRONLY | fs::flag::EXCL)) {
	case let f: io::file =>
		const ok = match (io::writeall(f, strings::toutf8("#!/bin/sh\nprintf '%s\\n' \"$LEVERET_PASS\"\n"))) {
		case size => yield true;
		case io::error => yield false;
		};
		io::close(f): void;
		if (!ok) {
			os::remove(path): void;
			free(path);
			return false;
		};
	case =>
		free(path);
		return false;
	};
	helper = path;
	append(secret, strings::toutf8(pass)...)!;
	return true;
};

export fn forget_passphrase() void = {
	for (let i = 0z; i < len(secret); i += 1) {
		secret[i] = 0;
	};
	delete(secret[..]);
	if (len(helper) > 0) {
		match (os::remove(helper)) {
		case => void;
		};
		free(helper);
		helper = "";
	};
};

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
			io::close(f): void;
			if (wrote) {
				return path;
			};
			os::remove(path): void;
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
	// these two run commands or pick up a repository nobody asked for
	append(argv, ["-c", "core.fsmonitor=false", "-c", "safe.bareRepository=explicit"]...)!;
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
	if (len(helper) > 0) {
		// ssh-keygen asks through this when there is no terminal to ask on
		exec::setenv(&cmd, "SSH_ASKPASS", helper)!;
		exec::setenv(&cmd, "SSH_ASKPASS_REQUIRE", "force")!;
		exec::setenv(&cmd, "LEVERET_PASS", strings::fromutf8_unsafe(secret))!;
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
