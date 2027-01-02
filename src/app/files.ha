// Files: opening and saving.

use charset;
use atomic;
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

fn write_file(path: str, data: []u8) bool = atomic::write(path, data);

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
	defer free(data);
	return editor_from(data, charset::detect(data));
};

fn editor_from(data: []u8, enc: charset::kind) editor::editor = {
	const text = charset::decode(data, enc);
	const crlf = editor::looks_crlf(text);
	const indent = editor::detect_indent(text);
	let ed = editor::new(buffer::from_bytes(text));
	ed.crlf = crlf;
	ed.indent = indent;
	ed.enc = enc;
	return ed;
};

// The file as UTF-8, the way an editor on it would show it.
fn read_text(path: str) ([]u8 | void) = {
	const data = match (read_file(path)) {
	case let d: []u8 => yield d;
	case void => return;
	};
	defer free(data);
	return charset::decode(data, charset::detect(data));
};

// Saves the buffer to path.
fn save(ed: *editor::editor, path: str) bool = {
	if (path == "") {
		fmt::errorln("no path to save to: start leveret with a file name")!;
		return false;
	};
	const text = buffer::to_bytes(&ed.buf);
	defer free(text);
	const data = match (charset::encode(text, ed.enc)) {
	case let d: []u8 => yield d;
	case charset::unmappable => return false;
	};
	defer free(data);
	if (!write_file(path, data)) {
		return false;
	};
	editor::mark_saved(ed);
	return true;
};
