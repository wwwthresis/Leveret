// Files: opening and saving.

use buffer;
use editor;
use fmt;
use fs;
use io;
use os;
use strings;

// Reads a whole file.
fn read_file(path: str) ([]u8 | void) = {
	const f = match (os::open(path)) {
	case let f: io::file =>
		yield f;
	case let err: fs::error =>
		fmt::errorfln("could not open {}: {}", path, fs::strerror(err))!;
		return void;
	};
	defer io::close(f)!;

	const data = match (io::drain(f)) {
	case let d: []u8 =>
		yield d;
	case let err: io::error =>
		fmt::errorfln("could not read {}: {}", path, io::strerror(err))!;
		return void;
	};
	return data;
};

// Writes data to a temp file next to path and renames it over the target, so a crash or a full
// disk can't leave half a file behind.
fn write_file(path: str, data: []u8) bool = {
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
	defer {
		if (owned) {
			free(real);
		};
	};

	let mode = 0o644: fs::mode;
	match (os::stat(real)) {
	case let st: fs::filestat =>
		mode = ((st.mode: uint) & 0o7777): fs::mode;
	case fs::error => void;
	};

	const tmp = strings::concat(real, ".leveret-tmp")!;
	defer free(tmp);
	const f = match (os::create(tmp, mode)) {
	case let f: io::file =>
		yield f;
	case fs::error =>
		// Read-only directory: all we can do is overwrite the file itself.
		return write_in_place(real, mode, data);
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
		match (os::remove(tmp)) {
		case void => void;
		case fs::error => void;
		};
	};
	return ok;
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

// What a file looked like on disk when we last read or wrote it.
type stamp = struct {
	known: bool,
	sec: i64,
	nsec: i64,
	sz: size,
};

fn stamp_of(path: str) stamp = {
	if (len(path) > 0) {
		// stat doesn't follow symlinks, so ask about the real file.
		match (os::realpath(path)) {
		case let real: str =>
			match (os::stat(real)) {
			case let st: fs::filestat =>
				return stamp { known = true, sec = st.mtime.sec, nsec = st.mtime.nsec, sz = st.sz };
			case fs::error => void;
			};
		case fs::error => void;
		};
	};
	return stamp { known = false, sec = 0, nsec = 0, sz = 0 };
};

fn same_stamp(x: stamp, y: stamp) bool =
	x.known == y.known && x.sec == y.sec && x.nsec == y.nsec && x.sz == y.sz;

// Opens the editor for path.
fn open_editor(path: str) (editor::editor | void) = {
	if (path == "" || !os::exists(path) || is_image(path)) {
		return editor::new(buffer::new());
	};
	const data = match (read_file(path)) {
	case let d: []u8 =>
		yield d;
	case void =>
		return void;
	};
	let ed = editor::new(buffer::from_bytes(data));
	ed.crlf = editor::looks_crlf(data);
	ed.indent = editor::detect_indent(data);
	return ed;
};

// Saves the buffer to path.
fn save(ed: *editor::editor, path: str) bool = {
	if (path == "") {
		fmt::errorln("no path to save to: start leveret with a file name")!;
		return false;
	};
	const data = buffer::to_bytes(&ed.buf);
	defer free(data);
	if (!write_file(path, data)) {
		return false;
	};
	editor::mark_saved(ed);
	return true;
};
