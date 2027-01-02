// Saving a file so that neither a crash nor a hostile folder can do damage.

use errors;
use fmt;
use fs;
use io;
use os;
use strings;
use time;
use unix;

let counter: u64 = 0;

// Writes data to a fresh temp file next to path and renames it over the target. The temp file is
// created with O_EXCL under a name nobody can guess, so a symlink planted in the project folder
// is never followed. Returns false after printing why.
export fn write(path: str, data: []u8) bool = {
	// Replace what a symlink points to, not the link.
	let real = path;
	let owned = false;
	match (os::realpath(path)) {
	case let r: str =>
		// The result is a shared static buffer: keep our own copy.
		real = strings::dup(r)!;
		owned = true;
	case fs::error => void;
	};
	defer if (owned) {
		free(real);
	};

	let mode = 0o644: fs::mode;
	match (os::stat(real)) {
	case let st: fs::filestat =>
		mode = ((st.mode: uint) & 0o7777): fs::mode;
	case fs::error => void;
	};

	let tmp = "";
	defer free(tmp);
	let f: io::file = 0;
	for (let try = 0z; true; try += 1) {
		free(tmp);
		tmp = temp_name(real);
		match (os::create(tmp, mode, fs::flag::WRONLY | fs::flag::EXCL)) {
		case let made: io::file =>
			f = made;
			break;
		case errors::exists =>
			if (try < 16) {
				continue;
			};
			return write_in_place(real, mode, data);
		case fs::error =>
			// Read-only directory: all we can do is overwrite the file itself.
			return write_in_place(real, mode, data);
		};
	};

	let ok = true;
	match (io::writeall(f, data)) {
	case size => void;
	case let err: io::error =>
		fmt::errorfln("could not write {}: {}", path, io::strerror(err))!;
		ok = false;
	};
	if (ok) {
		match (io::fsync(f)) {
		case void => void;
		case let err: io::error =>
			fmt::errorfln("could not sync {}: {}", path, io::strerror(err))!;
			ok = false;
		};
	};
	io::close(f)!;
	if (ok) {
		match (os::rename(tmp, real)) {
		case void => void;
		case let err: fs::error =>
			fmt::errorfln("could not replace {}: {}", path, fs::strerror(err))!;
			ok = false;
		};
	};
	if (!ok) {
		os::remove(tmp): void;
	};
	return ok;
};

// ".name.<pid>-<clock>-<n>.leveret-tmp" in the folder of path.
fn temp_name(path: str) str = {
	counter += 1;
	const now = time::now(time::clock::MONOTONIC);
	const (dir, base) = match (strings::rindex(path, '/')) {
	case let i: size =>
		const b = strings::toutf8(path);
		yield (strings::fromutf8_unsafe(b[..i + 1]), strings::fromutf8_unsafe(b[i + 1..]));
	case void =>
		yield ("", path);
	};
	return fmt::asprintf("{}.{}.{}-{}-{}.leveret-tmp", dir, base, unix::getpid(): int, now.nsec, counter)!;
};

fn write_in_place(path: str, mode: fs::mode, data: []u8) bool = {
	const f = match (os::create(path, mode)) {
	case let f: io::file =>
		yield f;
	case let err: fs::error =>
		fmt::errorfln("could not create {}: {}", path, fs::strerror(err))!;
		return false;
	};
	defer io::close(f)!;
	match (io::writeall(f, data)) {
	case size =>
		return true;
	case let err: io::error =>
		fmt::errorfln("could not write {}: {}", path, io::strerror(err))!;
		return false;
	};
};

fn scratch() str = {
	const dir = fmt::asprintf("/tmp/leveret-atomic-{}-{}", unix::getpid(): int, time::now(time::clock::MONOTONIC).nsec)!;
	os::mkdirs(dir, 0o755: fs::mode)!;
	return dir;
};

fn slurp(path: str) str = {
	const f = os::open(path)!;
	defer io::close(f)!;
	const d = io::drain(f)!;
	defer free(d);
	return strings::dup(strings::fromutf8(d)!)!;
};

fn listing(dir: str) size = {
	const it = os::iter(dir)!;
	defer fs::finish(it);
	let n = 0z;
	for (true) {
		match (fs::next(it)!) {
		case let d: fs::dirent =>
			n += 1;
		case done =>
			break;
		};
	};
	return n;
};

@test fn write_replaces_the_file() void = {
	const dir = scratch();
	defer free(dir);
	defer os::rmdirall(dir)!;
	const p = strings::concat(dir, "/a.txt")!;
	defer free(p);
	assert(write(p, strings::toutf8("one")));
	assert(write(p, strings::toutf8("two")));
	const got = slurp(p);
	defer free(got);
	assert(got == "two");
	// no temp file stays behind
	assert(listing(dir) == 1);
};

@test fn write_keeps_the_mode() void = {
	const dir = scratch();
	defer free(dir);
	defer os::rmdirall(dir)!;
	const p = strings::concat(dir, "/run.sh")!;
	defer free(p);
	assert(write(p, strings::toutf8("a")));
	os::chmod(p, 0o755: fs::mode)!;
	assert(write(p, strings::toutf8("b")));
	assert((os::stat(p)!.mode: uint & 0o777) == 0o755);
};

// The name the editor used to pick: a link planted there must stay untouched.
@test fn planted_link_is_not_followed() void = {
	const dir = scratch();
	defer free(dir);
	defer os::rmdirall(dir)!;
	const victim = strings::concat(dir, "/victim")!;
	defer free(victim);
	assert(write(victim, strings::toutf8("precious")));
	const p = strings::concat(dir, "/a.txt")!;
	defer free(p);
	const trap = strings::concat(p, ".leveret-tmp")!;
	defer free(trap);
	os::symlink(victim, trap)!;
	assert(write(p, strings::toutf8("new")));
	const v = slurp(victim);
	defer free(v);
	assert(v == "precious");
	const got = slurp(p);
	defer free(got);
	assert(got == "new");
};

@test fn write_goes_through_a_symlink_to_the_target() void = {
	const dir = scratch();
	defer free(dir);
	defer os::rmdirall(dir)!;
	const real = strings::concat(dir, "/real.txt")!;
	defer free(real);
	const link = strings::concat(dir, "/link.txt")!;
	defer free(link);
	assert(write(real, strings::toutf8("a")));
	os::symlink(real, link)!;
	assert(write(link, strings::toutf8("b")));
	const got = slurp(real);
	defer free(got);
	assert(got == "b");
	// still a link
	assert(os::readlink(link) is str);
};
