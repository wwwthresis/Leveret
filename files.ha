// Files: opening and saving.

use buffer;
use editor;
use fmt;
use fs;
use io;
use os;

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

// Writes data to a file (creates or overwrites).
fn write_file(path: str, data: []u8) bool = {
	const f = match (os::create(path, 0o644: fs::mode)) {
	case let f: io::file =>
		yield f;
	case let err: fs::error =>
		fmt::errorfln("could not create {}: {}", path, fs::strerror(err))!;
		return false;
	};
	defer io::close(f)!;

	const ok = match (io::writeall(f, data)) {
	case size =>
		yield true;
	case let err: io::error =>
		fmt::errorfln("could not write {}: {}", path, io::strerror(err))!;
		yield false;
	};
	return ok;
};

// Opens the editor for path.
fn open_editor(path: str) (editor::editor | void) = {
	if (path == "" || !os::exists(path)) {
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
