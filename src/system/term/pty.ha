use time;
use types::c;

type winsize = struct {
	rows: u16,
	cols: u16,
	xpixel: u16,
	ypixel: u16,
};

@symbol("forkpty") fn forkpty(master: *int, name: nullable *u8, termp: nullable *opaque, win: *winsize) int;
@symbol("execvp") fn execvp(file: *const c::char, argv: *[*]nullable *const c::char) int;
@symbol("chdir") fn chdir(path: *const c::char) int;
@symbol("setenv") fn setenv(name: *const c::char, value: *const c::char, overwrite: int) int;
@symbol("_exit") fn _exit(code: int) never;
@symbol("fcntl") fn fcntl(fd: int, cmd: int, arg: int) int;
@symbol("read") fn c_read(fd: int, buf: *opaque, n: size) i64;
@symbol("write") fn c_write(fd: int, buf: *const opaque, n: size) i64;
@symbol("ioctl") fn ioctl(fd: int, req: u64, arg: *opaque) int;
@symbol("waitpid") fn waitpid(pid: int, status: *int, options: int) int;
@symbol("kill") fn kill(pid: int, sig: int) int;
@symbol("close") fn c_close(fd: int) int;
@symbol("tcgetpgrp") fn tcgetpgrp(fd: int) int;
@symbol("__errno_location") fn errno_loc() *int;

// libc is used directly: rt's syscall wrappers differ between Hare builds.
def F_GETFL: int = 3;
def F_SETFL: int = 4;
def O_NONBLOCK: int = 0o4000;
def EAGAIN: int = 11;
def EINTR: int = 4;
def WNOHANG: int = 1;
def SIGHUP: int = 1;

def TIOCSWINSZ: u64 = 0x5414;

// A child process on the other end of a pseudo-terminal.
export type pty = struct {
	fd: int,
	pid: int,
	dead: bool,
};

export type error = !void;

// Starts argv[0] on a new pseudo-terminal, in directory cwd (kept as is when empty).
export fn spawn(argv: []str, cwd: str, cols: u16, rows: u16) (pty | error) = {
	if (len(argv) == 0) {
		return error;
	};
	// everything the child needs is prepared before fork
	let cargv: [16]nullable *const c::char = [null...];
	if (len(argv) >= len(cargv)) {
		return error;
	};
	for (let i = 0z; i < len(argv); i += 1) {
		cargv[i] = c::fromstr(argv[i])!;
	};
	const ccwd = if (len(cwd) > 0) c::fromstr(cwd)! else null;
	const term = c::fromstr("TERM")!;
	const xterm = c::fromstr("xterm-256color")!;
	const colorterm = c::fromstr("COLORTERM")!;
	const truecolor = c::fromstr("truecolor")!;

	let ws = winsize { rows = rows, cols = cols, xpixel = 0, ypixel = 0 };
	let master = 0;
	const pid = forkpty(&master, null, null, &ws);
	if (pid < 0) {
		return error;
	};
	if (pid == 0) {
		match (ccwd) {
		case let p: *const c::char =>
			chdir(p);
		case null => void;
		};
		setenv(term, xterm, 1);
		setenv(colorterm, truecolor, 1);
		execvp(cargv[0] as *const c::char, &cargv);
		_exit(127);
	};
	// reads must never stall a frame
	const fl = fcntl(master, F_GETFL, 0);
	fcntl(master, F_SETFL, (if (fl < 0) 0 else fl) | O_NONBLOCK);
	return pty { fd = master, pid = pid, dead = false };
};

// Reads whatever the child printed since the last call; empty when nothing is waiting.
export fn read(p: *pty, buf: []u8) size = {
	if (p.dead) {
		return 0;
	};
	const n = c_read(p.fd, buf: *[*]u8, len(buf));
	if (n > 0) {
		return n: size;
	};
	// EAGAIN: nothing to read right now; anything else means the child is gone
	if (n < 0 && (*errno_loc() == EAGAIN || *errno_loc() == EINTR)) {
		return 0;
	};
	p.dead = true;
	return 0;
};

export fn write(p: *pty, data: []u8) void = {
	if (p.dead) {
		return;
	};
	let at = 0z;
	for (at < len(data)) {
		const n = c_write(p.fd, &data[at], len(data) - at);
		if (n >= 0) {
			at += n: size;
			continue;
		};
		// a full pipe is retried, nothing else is worth waiting for
		const e = *errno_loc();
		if (e != EAGAIN && e != EINTR) {
			return;
		};
	};
};

export fn resize_pty(p: *pty, cols: u16, rows: u16) void = {
	let ws = winsize { rows = rows, cols = cols, xpixel = 0, ypixel = 0 };
	ioctl(p.fd, TIOCSWINSZ, &ws);
};

// Some program has the terminal, not the shell at its prompt.
export fn busy(p: *pty) bool = {
	if (p.dead) {
		return false;
	};
	const fg = tcgetpgrp(p.fd);
	return fg > 0 && fg != p.pid;
};

// True while the child runs; reaps it once it has exited.
export fn alive(p: *pty) bool = {
	if (p.dead && p.pid == 0) {
		return false;
	};
	let status = 0;
	const r = waitpid(p.pid, &status, WNOHANG);
	if (r == p.pid) {
		p.pid = 0;
		p.dead = true;
		return false;
	};
	if (r < 0) {
		p.dead = true;
		return false;
	};
	return true;
};

export fn close(p: *pty) void = {
	if (p.pid != 0) {
		kill(p.pid, SIGHUP);
		let status = 0;
		waitpid(p.pid, &status, WNOHANG);
	};
	c_close(p.fd);
	p.dead = true;
	p.pid = 0;
};

@test fn runs_a_command_on_a_pty() void = {
	let p = match (spawn(["/bin/sh", "-c", "printf 'hi there'"], "/", 80, 24)) {
	case let p: pty =>
		yield p;
	case error =>
		abort("spawn failed");
	};
	defer close(&p);
	let got: []u8 = [];
	defer free(got);
	let buf: [256]u8 = [0...];
	for (let i = 0z; i < 200 && len(got) < 8; i += 1) {
		const n = read(&p, buf[..]);
		append(got, buf[..n]...)!;
		if (n == 0) {
			time::sleep(10 * time::MILLISECOND);
		};
	};
	assert(len(got) >= 8);
	assert(got[0] == 'h' && got[1] == 'i');
};
