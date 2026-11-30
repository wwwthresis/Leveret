use rt;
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
	const fl = match (rt::fcntl(master, rt::F_GETFL, void)) {
	case let n: int =>
		yield n;
	case rt::errno =>
		yield 0;
	};
	match (rt::fcntl(master, rt::F_SETFL, fl | rt::O_NONBLOCK)) {
	case => void;
	};
	return pty { fd = master, pid = pid, dead = false };
};

// Reads whatever the child printed since the last call; empty when nothing is waiting.
export fn read(p: *pty, buf: []u8) size = {
	if (p.dead) {
		return 0;
	};
	match (rt::read(p.fd, buf: *[*]u8, len(buf))) {
	case let n: size =>
		if (n == 0) {
			p.dead = true;
		};
		return n;
	case let e: rt::errno =>
		// EAGAIN: nothing to read right now; anything else means the child is gone
		if (e != rt::EAGAIN) {
			p.dead = true;
		};
		return 0;
	};
};

export fn write(p: *pty, data: []u8) void = {
	if (p.dead) {
		return;
	};
	let at = 0z;
	for (at < len(data)) {
		match (rt::write(p.fd, &data[at]: *const opaque, len(data) - at)) {
		case let n: size =>
			at += n;
		case let e: rt::errno =>
			// a full pipe is retried, nothing else is worth waiting for
			if (e != rt::EAGAIN) {
				return;
			};
		};
	};
};

export fn resize_pty(p: *pty, cols: u16, rows: u16) void = {
	let ws = winsize { rows = rows, cols = cols, xpixel = 0, ypixel = 0 };
	match (rt::ioctl(p.fd, TIOCSWINSZ, &ws: *opaque)) {
	case => void;
	};
};

// True while the child runs; reaps it once it has exited.
export fn alive(p: *pty) bool = {
	if (p.dead && p.pid == 0) {
		return false;
	};
	let status = 0;
	match (rt::wait4(p.pid, &status, rt::WNOHANG, null)) {
	case let r: rt::pid_t =>
		if (r == p.pid) {
			p.pid = 0;
			p.dead = true;
			return false;
		};
		return true;
	case rt::errno =>
		p.dead = true;
		return false;
	};
};

export fn close(p: *pty) void = {
	if (p.pid != 0) {
		match (rt::kill(p.pid, rt::SIGHUP)) {
		case => void;
		};
		let status = 0;
		match (rt::wait4(p.pid, &status, rt::WNOHANG, null)) {
		case => void;
		};
	};
	match (rt::close(p.fd)) {
	case => void;
	};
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
