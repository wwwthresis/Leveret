// A terminal emulator in the xterm family: feed it what the program prints, read the cell grid.

use strings;

export def BOLD: u8 = 1;
export def DIM: u8 = 2;
export def ITALIC: u8 = 4;
export def UNDERLINE: u8 = 8;
export def REVERSE: u8 = 16;
export def STRIKE: u8 = 32;

// Colors: 0 is the default, 0x01rrggbb a direct color, 0x02000000 | n palette entry n (0..255).
export def DEFAULT: u32 = 0;
export def RGB: u32 = 0x01000000;
export def INDEXED: u32 = 0x02000000;

def SCROLLBACK: size = 3000;

export type cell = struct {
	// Unicode scalar, 0 for an empty cell.
	ch: u32,
	fg: u32,
	bg: u32,
	attr: u8,
};

export type pen = struct {
	fg: u32,
	bg: u32,
	attr: u8,
};

export type mode = enum u8 {
	GROUND,
	ESC,
	// ESC followed by an intermediate such as '(' (charset selection)
	ESC_INTERM,
	CSI,
	OSC,
	// strings we skip: DCS, APC, PM, SOS
	STRING,
};

export type screen = struct {
	cols: size,
	rows: size,
	cells: []cell,
	// the buffer that is not on display (alternate screen swaps with it)
	other: []cell,
	alt: bool,
	cx: size,
	cy: size,
	// a character was written in the last column: the wrap happens with the next one
	pending_wrap: bool,
	pen: pen,
	saved_x: size,
	saved_y: size,
	saved_pen: pen,
	top: size,
	bot: size,
	scrollback: [][]cell,
	// how many lines the view is scrolled back
	view: size,
	// modes
	cursor_visible: bool,
	app_cursor: bool,
	bracketed_paste: bool,
	autowrap: bool,
	origin: bool,
	// DEC special graphics in G0
	line_draw: bool,
	// what the program asked to be written back (answers to queries)
	reply: []u8,
	title: str,
	// parser
	state: mode,
	params: [16]int,
	nparams: size,
	// which of the numeric parameters has had a digit
	has_digit: bool,
	prefix: u8,
	interm: u8,
	osc: []u8,
	utf: [4]u8,
	utf_have: size,
	utf_need: size,
};

export fn new(cols: size, rows: size) screen = {
	let s = screen {
		cols = 0, rows = 0, cells = [], other = [], alt = false,
		cx = 0, cy = 0, pending_wrap = false,
		pen = pen { fg = 0, bg = 0, attr = 0 },
		saved_x = 0, saved_y = 0, saved_pen = pen { fg = 0, bg = 0, attr = 0 },
		top = 0, bot = 0, scrollback = [], view = 0,
		cursor_visible = true, app_cursor = false, bracketed_paste = false,
		autowrap = true, origin = false, line_draw = false,
		reply = [], title = "",
		state = mode::GROUND, params = [0...], nparams = 0, has_digit = false,
		prefix = 0, interm = 0, osc = [], utf = [0...], utf_have = 0, utf_need = 0,
	};
	s.cols = cols;
	s.rows = rows;
	s.cells = alloc([empty_cell(&s.pen)...], cols * rows)!;
	s.other = alloc([empty_cell(&s.pen)...], cols * rows)!;
	s.bot = rows - 1;
	return s;
};

export fn finish(s: *screen) void = {
	free(s.cells);
	free(s.other);
	for (let i = 0z; i < len(s.scrollback); i += 1) {
		free(s.scrollback[i]);
	};
	free(s.scrollback);
	free(s.reply);
	free(s.title);
	free(s.osc);
};

fn empty_cell(p: *pen) cell = cell { ch = 0, fg = 0, bg = p.bg, attr = 0 };

// The cell grid is small, so resizing just rebuilds it and keeps what still fits.
export fn resize_grid(s: *screen, cols: size, rows: size) void = {
	if (cols == s.cols && rows == s.rows) {
		return;
	};
	if (cols == 0 || rows == 0) {
		return;
	};
	const fresh = alloc([empty_cell(&s.pen)...], cols * rows)!;
	const fresh2 = alloc([empty_cell(&s.pen)...], cols * rows)!;
	// keep the bottom of the screen, like a shrinking terminal window does
	let shift = 0z;
	if (s.cy >= rows) {
		shift = s.cy + 1 - rows;
	};
	for (let y = 0z; y < rows && y + shift < s.rows; y += 1) {
		for (let x = 0z; x < cols && x < s.cols; x += 1) {
			fresh[y * cols + x] = s.cells[(y + shift) * s.cols + x];
		};
	};
	free(s.cells);
	free(s.other);
	s.cells = fresh;
	s.other = fresh2;
	s.cols = cols;
	s.rows = rows;
	s.cy = if (s.cy >= shift) s.cy - shift else 0;
	if (s.cy >= rows) {
		s.cy = rows - 1;
	};
	if (s.cx >= cols) {
		s.cx = cols - 1;
	};
	s.top = 0;
	s.bot = rows - 1;
	s.pending_wrap = false;
	s.view = 0;
};

// ---- reading ----

// Row r of what is on display (honours the scrollback offset). Rows from the history can have
// another width than the screen.
export fn line(s: *screen, r: size) []cell = {
	const hist = len(s.scrollback);
	const idx = hist + r - s.view;
	if (idx < hist) {
		return s.scrollback[idx];
	};
	const y = idx - hist;
	return s.cells[y * s.cols..(y + 1) * s.cols];
};

export fn scroll_view(s: *screen, delta: int) void = {
	if (s.alt) {
		return;
	};
	const max = len(s.scrollback);
	const v = (s.view: int) + delta;
	s.view = if (v < 0) 0 else if (v > max: int) max else v: size;
};

// ---- editing primitives ----

fn row(s: *screen, y: size) []cell = s.cells[y * s.cols..(y + 1) * s.cols];

fn clear_cells(s: *screen, cs: []cell) void = {
	const e = empty_cell(&s.pen);
	for (let i = 0z; i < len(cs); i += 1) {
		cs[i] = e;
	};
};

fn scroll_up(s: *screen, n: size) void = {
	const span = s.bot - s.top + 1;
	const n = if (n > span) span else n;
	for (let k = 0z; k < n; k += 1) {
		if (s.top == 0 && !s.alt) {
			const copy = alloc(row(s, 0)...)!;
			append(s.scrollback, copy)!;
			if (len(s.scrollback) > SCROLLBACK) {
				free(s.scrollback[0]);
				delete(s.scrollback[0]);
			};
			if (s.view > 0) {
				s.view += 1;
			};
		};
		for (let y = s.top; y < s.bot; y += 1) {
			const dst = row(s, y);
			const src = row(s, y + 1);
			dst[..] = src[..];
		};
		clear_cells(s, row(s, s.bot));
	};
};

fn scroll_down(s: *screen, n: size) void = {
	const span = s.bot - s.top + 1;
	const n = if (n > span) span else n;
	for (let k = 0z; k < n; k += 1) {
		for (let y = s.bot; y > s.top; y -= 1) {
			const dst = row(s, y);
			const src = row(s, y - 1);
			dst[..] = src[..];
		};
		clear_cells(s, row(s, s.top));
	};
};

fn linefeed(s: *screen) void = {
	if (s.cy == s.bot) {
		scroll_up(s, 1);
	} else if (s.cy + 1 < s.rows) {
		s.cy += 1;
	};
};

fn put(s: *screen, ch: u32) void = {
	// zero-width marks have no cell of their own
	if ((ch >= 0x300 && ch < 0x370) || ch == 0x200b || ch == 0x200d || (ch >= 0xfe00 && ch <= 0xfe0f)) {
		return;
	};
	if (s.pending_wrap && s.autowrap) {
		s.cx = 0;
		linefeed(s);
	};
	s.pending_wrap = false;
	if (s.line_draw && ch < 128) {
		ch = line_draw_char(ch);
	};
	s.cells[s.cy * s.cols + s.cx] = cell { ch = ch, fg = s.pen.fg, bg = s.pen.bg, attr = s.pen.attr };
	if (s.cx + 1 < s.cols) {
		s.cx += 1;
	} else {
		s.pending_wrap = true;
	};
};

fn line_draw_char(c: u32) u32 = {
	switch (c) {
	case 'j' => return 0x2518;
	case 'k' => return 0x2510;
	case 'l' => return 0x250c;
	case 'm' => return 0x2514;
	case 'n' => return 0x253c;
	case 'q' => return 0x2500;
	case 't' => return 0x251c;
	case 'u' => return 0x2524;
	case 'v' => return 0x2534;
	case 'w' => return 0x252c;
	case 'x' => return 0x2502;
	case 'a' => return 0x2592;
	case '`' => return 0x25c6;
	case 'f' => return 0xb0;
	case 'g' => return 0xb1;
	case 'o' => return 0x23ba;
	case 's' => return 0x23bd;
	case => return c;
	};
};

fn goto(s: *screen, x: size, y: size) void = {
	s.cx = if (x >= s.cols) s.cols - 1 else x;
	let lo = 0z;
	let hi = s.rows - 1;
	if (s.origin) {
		lo = s.top;
		hi = s.bot;
	};
	const yy = if (s.origin) y + s.top else y;
	s.cy = if (yy < lo) lo else if (yy > hi) hi else yy;
	s.pending_wrap = false;
};

fn erase_display(s: *screen, how: int) void = {
	switch (how) {
	case 0 =>
		clear_cells(s, s.cells[s.cy * s.cols + s.cx..]);
	case 1 =>
		clear_cells(s, s.cells[..s.cy * s.cols + s.cx + 1]);
	case 2 =>
		clear_cells(s, s.cells[..]);
	case 3 =>
		for (let i = 0z; i < len(s.scrollback); i += 1) {
			free(s.scrollback[i]);
		};
		delete(s.scrollback[..]);
		s.view = 0;
	case => void;
	};
};

fn erase_line(s: *screen, how: int) void = {
	const r = row(s, s.cy);
	switch (how) {
	case 0 =>
		clear_cells(s, r[s.cx..]);
	case 1 =>
		clear_cells(s, r[..s.cx + 1]);
	case 2 =>
		clear_cells(s, r[..]);
	case => void;
	};
};

fn insert_lines(s: *screen, n: size) void = {
	if (s.cy < s.top || s.cy > s.bot) {
		return;
	};
	const saved = s.top;
	s.top = s.cy;
	scroll_down(s, n);
	s.top = saved;
	s.cx = 0;
	s.pending_wrap = false;
};

fn delete_lines(s: *screen, n: size) void = {
	if (s.cy < s.top || s.cy > s.bot) {
		return;
	};
	const saved = s.top;
	s.top = s.cy;
	// lines removed from the middle of the screen never reach the history
	const was_alt = s.alt;
	s.alt = true;
	scroll_up(s, n);
	s.alt = was_alt;
	s.top = saved;
	s.cx = 0;
	s.pending_wrap = false;
};

fn insert_chars(s: *screen, n: size) void = {
	const r = row(s, s.cy);
	const n = if (n > s.cols - s.cx) s.cols - s.cx else n;
	for (let x = s.cols - 1; x >= s.cx + n; x -= 1) {
		r[x] = r[x - n];
	};
	clear_cells(s, r[s.cx..s.cx + n]);
};

fn delete_chars(s: *screen, n: size) void = {
	const r = row(s, s.cy);
	const n = if (n > s.cols - s.cx) s.cols - s.cx else n;
	for (let x = s.cx; x + n < s.cols; x += 1) {
		r[x] = r[x + n];
	};
	clear_cells(s, r[s.cols - n..]);
};

fn swap_screens(s: *screen, to_alt: bool) void = {
	if (s.alt == to_alt) {
		return;
	};
	const tmp = s.cells;
	s.cells = s.other;
	s.other = tmp;
	s.alt = to_alt;
	s.view = 0;
	if (to_alt) {
		clear_cells(s, s.cells[..]);
	};
};

fn reset(s: *screen) void = {
	swap_screens(s, false);
	s.pen = pen { fg = 0, bg = 0, attr = 0 };
	clear_cells(s, s.cells[..]);
	s.cx = 0;
	s.cy = 0;
	s.top = 0;
	s.bot = s.rows - 1;
	s.cursor_visible = true;
	s.app_cursor = false;
	s.bracketed_paste = false;
	s.autowrap = true;
	s.origin = false;
	s.line_draw = false;
	s.pending_wrap = false;
};

// ---- parser ----

export fn feed(s: *screen, data: []u8) void = {
	for (let i = 0z; i < len(data); i += 1) {
		byte(s, data[i]);
	};
};

fn byte(s: *screen, b: u8) void = {
	// controls act in every state except inside strings
	if (b == 0x18 || b == 0x1a) {
		s.state = mode::GROUND;
		return;
	};
	switch (s.state) {
	case mode::GROUND =>
		ground(s, b);
	case mode::ESC =>
		escape(s, b);
	case mode::ESC_INTERM =>
		if (s.interm == '(' || s.interm == ')') {
			if (s.interm == '(') {
				s.line_draw = b == '0';
			};
		};
		s.state = mode::GROUND;
	case mode::CSI =>
		csi_byte(s, b);
	case mode::OSC =>
		if (b == 0x07) {
			osc_done(s);
			s.state = mode::GROUND;
		} else if (b == 0x1b) {
			// ESC \ ends the string; the backslash is swallowed as a plain escape
			osc_done(s);
			s.state = mode::ESC;
		} else if (len(s.osc) < 4096) {
			append(s.osc, b)!;
		};
	case mode::STRING =>
		if (b == 0x07) {
			s.state = mode::GROUND;
		} else if (b == 0x1b) {
			s.state = mode::ESC;
		};
	};
};

fn ground(s: *screen, b: u8) void = {
	if (s.utf_need > 0) {
		if (b & 0xc0 == 0x80) {
			s.utf[s.utf_have] = b;
			s.utf_have += 1;
			if (s.utf_have == s.utf_need) {
				const bytes = s.utf[..s.utf_have];
				s.utf_need = 0;
				s.utf_have = 0;
				match (strings::fromutf8(bytes)) {
				case let t: str =>
					let it = strings::iter(t);
					match (strings::next(&it)) {
					case let r: rune =>
						put(s, r: u32);
					case => void;
					};
				case => void;
				};
			};
			return;
		};
		// a broken sequence: drop it and treat this byte on its own
		s.utf_need = 0;
		s.utf_have = 0;
	};
	if (b >= 0x20 && b < 0x7f) {
		put(s, b);
		return;
	};
	if (b >= 0xc2 && b < 0xf5) {
		s.utf[0] = b;
		s.utf_have = 1;
		s.utf_need = if (b < 0xe0) 2 else if (b < 0xf0) 3 else 4;
		return;
	};
	switch (b) {
	case 0x07 => void;
	case 0x08 =>
		if (s.cx > 0) {
			s.cx -= 1;
		};
		s.pending_wrap = false;
	case 0x09 =>
		let x = (s.cx / 8 + 1) * 8;
		s.cx = if (x >= s.cols) s.cols - 1 else x;
		s.pending_wrap = false;
	case 0x0a, 0x0b, 0x0c =>
		linefeed(s);
	case 0x0d =>
		s.cx = 0;
		s.pending_wrap = false;
	case 0x1b =>
		s.state = mode::ESC;
	case => void;
	};
};

fn escape(s: *screen, b: u8) void = {
	s.state = mode::GROUND;
	switch (b) {
	case '[' =>
		s.state = mode::CSI;
		s.nparams = 0;
		s.has_digit = false;
		s.prefix = 0;
		s.interm = 0;
		s.params = [0...];
	case ']' =>
		s.state = mode::OSC;
		delete(s.osc[..]);
	case 'P', '_', '^', 'X' =>
		s.state = mode::STRING;
	case '(', ')', '*', '+', '#', '%' =>
		s.interm = b;
		s.state = mode::ESC_INTERM;
	case '7' =>
		s.saved_x = s.cx;
		s.saved_y = s.cy;
		s.saved_pen = s.pen;
	case '8' =>
		s.cx = s.saved_x;
		s.cy = s.saved_y;
		s.pen = s.saved_pen;
		s.pending_wrap = false;
	case 'D' =>
		linefeed(s);
	case 'E' =>
		s.cx = 0;
		linefeed(s);
	case 'M' =>
		if (s.cy == s.top) {
			scroll_down(s, 1);
		} else if (s.cy > 0) {
			s.cy -= 1;
		};
	case 'c' =>
		reset(s);
	case '\\' => void;
	case => void;
	};
};

fn osc_done(s: *screen) void = {
	const text = match (strings::fromutf8(s.osc)) {
	case let t: str =>
		yield t;
	case =>
		return;
	};
	const (cmd, rest) = strings::cut(text, ";");
	if (cmd == "0" || cmd == "2") {
		free(s.title);
		s.title = strings::dup(rest)!;
	};
};

fn csi_byte(s: *screen, b: u8) void = {
	if (b >= '0' && b <= '9') {
		if (s.nparams == 0) {
			s.nparams = 1;
		};
		const i = s.nparams - 1;
		if (i < len(s.params)) {
			s.params[i] = s.params[i] * 10 + (b - '0'): int;
			if (s.params[i] > 100000) {
				s.params[i] = 100000;
			};
		};
		s.has_digit = true;
		return;
	};
	if (b == ';' || b == ':') {
		if (s.nparams == 0) {
			s.nparams = 1;
		};
		if (s.nparams < len(s.params)) {
			s.nparams += 1;
		};
		return;
	};
	if (b == '?' || b == '>' || b == '<' || b == '=') {
		s.prefix = b;
		return;
	};
	if (b >= 0x20 && b <= 0x2f) {
		s.interm = b;
		return;
	};
	if (b >= 0x40 && b <= 0x7e) {
		csi_dispatch(s, b);
		s.state = mode::GROUND;
		return;
	};
	// anything else inside a sequence is dropped
};

// Parameter i, or dflt when missing or zero.
fn arg(s: *screen, i: size, dflt: int) int = {
	if (i >= s.nparams || s.params[i] == 0) {
		return dflt;
	};
	return s.params[i];
};

fn count(s: *screen, i: size) size = arg(s, i, 1): size;

fn csi_dispatch(s: *screen, f: u8) void = {
	if (s.prefix == '?') {
		if (f == 'h' || f == 'l') {
			for (let i = 0z; i < (if (s.nparams == 0) 1z else s.nparams); i += 1) {
				private_mode(s, s.params[i], f == 'h');
			};
		};
		return;
	};
	if (s.prefix == '>') {
		// secondary device attributes: pretend to be a recent xterm
		if (f == 'c') {
			append(s.reply, strings::toutf8("\x1b[>0;276;0c")...)!;
		};
		return;
	};
	if (s.interm != 0) {
		return;
	};
	switch (f) {
	case 'A' =>
		const n = count(s, 0);
		const lo = if (s.cy >= s.top) s.top else 0z;
		s.cy = if (s.cy < lo + n) lo else s.cy - n;
		s.pending_wrap = false;
	case 'B', 'e' =>
		const n = count(s, 0);
		const hi = if (s.cy <= s.bot) s.bot else s.rows - 1;
		s.cy = if (s.cy + n > hi) hi else s.cy + n;
		s.pending_wrap = false;
	case 'C', 'a' =>
		const n = count(s, 0);
		s.cx = if (s.cx + n >= s.cols) s.cols - 1 else s.cx + n;
		s.pending_wrap = false;
	case 'D' =>
		const n = count(s, 0);
		s.cx = if (s.cx < n) 0 else s.cx - n;
		s.pending_wrap = false;
	case 'E' =>
		s.cx = 0;
		s.cy = if (s.cy + count(s, 0) > s.rows - 1) s.rows - 1 else s.cy + count(s, 0);
		s.pending_wrap = false;
	case 'F' =>
		s.cx = 0;
		s.cy = if (s.cy < count(s, 0)) 0 else s.cy - count(s, 0);
		s.pending_wrap = false;
	case 'G', '`' =>
		goto(s, count(s, 0) - 1, if (s.origin) s.cy - s.top else s.cy);
	case 'H', 'f' =>
		goto(s, count(s, 1) - 1, count(s, 0) - 1);
	case 'd' =>
		goto(s, s.cx, count(s, 0) - 1);
	case 'J' =>
		erase_display(s, if (s.nparams == 0) 0 else s.params[0]);
	case 'K' =>
		erase_line(s, if (s.nparams == 0) 0 else s.params[0]);
	case 'L' =>
		insert_lines(s, count(s, 0));
	case 'M' =>
		delete_lines(s, count(s, 0));
	case '@' =>
		insert_chars(s, count(s, 0));
	case 'P' =>
		delete_chars(s, count(s, 0));
	case 'X' =>
		const n = count(s, 0);
		const end = if (s.cx + n > s.cols) s.cols else s.cx + n;
		clear_cells(s, row(s, s.cy)[s.cx..end]);
	case 'S' =>
		scroll_up(s, count(s, 0));
	case 'T' =>
		scroll_down(s, count(s, 0));
	case 'm' =>
		sgr(s);
	case 'r' =>
		const t = count(s, 0);
		const b = if (s.nparams < 2 || s.params[1] == 0) s.rows else (s.params[1]: size);
		if (t < b && b <= s.rows) {
			s.top = t - 1;
			s.bot = b - 1;
			goto(s, 0, 0);
		};
	case 's' =>
		s.saved_x = s.cx;
		s.saved_y = s.cy;
	case 'u' =>
		s.cx = s.saved_x;
		s.cy = s.saved_y;
	case 'n' =>
		if (arg(s, 0, 0) == 6) {
			const y = if (s.origin) s.cy - s.top else s.cy;
			const text = fmt_cursor(y + 1, s.cx + 1);
			append(s.reply, text...)!;
			free(text);
		} else if (arg(s, 0, 0) == 5) {
			append(s.reply, strings::toutf8("\x1b[0n")...)!;
		};
	case 'c' =>
		if (arg(s, 0, 0) == 0) {
			append(s.reply, strings::toutf8("\x1b[?62;c")...)!;
		};
	case 'h', 'l' => void;
	case => void;
	};
};

fn fmt_cursor(y: size, x: size) []u8 = {
	let out: []u8 = [];
	append(out, strings::toutf8("\x1b[")...)!;
	out = append_num(out, y);
	append(out, ';')!;
	out = append_num(out, x);
	append(out, 'R')!;
	return out;
};

fn append_num(out: []u8, n: size) []u8 = {
	let digits: [20]u8 = [0...];
	let k = 0z;
	let v = n;
	for (v > 0 || k == 0) {
		digits[k] = '0' + (v % 10): u8;
		v /= 10;
		k += 1;
	};
	for (k > 0) {
		k -= 1;
		append(out, digits[k])!;
	};
	return out;
};

fn private_mode(s: *screen, n: int, on: bool) void = {
	switch (n) {
	case 1 =>
		s.app_cursor = on;
	case 6 =>
		s.origin = on;
		goto(s, 0, 0);
	case 7 =>
		s.autowrap = on;
	case 25 =>
		s.cursor_visible = on;
	case 47, 1047 =>
		swap_screens(s, on);
	case 1049 =>
		if (on) {
			s.saved_x = s.cx;
			s.saved_y = s.cy;
			s.saved_pen = s.pen;
			swap_screens(s, true);
		} else {
			swap_screens(s, false);
			s.cx = s.saved_x;
			s.cy = s.saved_y;
			s.pen = s.saved_pen;
		};
	case 2004 =>
		s.bracketed_paste = on;
	case => void;
	};
};

fn sgr(s: *screen) void = {
	if (s.nparams == 0) {
		s.pen = pen { fg = 0, bg = 0, attr = 0 };
		return;
	};
	let i = 0z;
	for (i < s.nparams) {
		const p = s.params[i];
		i += 1;
		switch (p) {
		case 0 =>
			s.pen = pen { fg = 0, bg = 0, attr = 0 };
		case 1 =>
			s.pen.attr |= BOLD;
		case 2 =>
			s.pen.attr |= DIM;
		case 3 =>
			s.pen.attr |= ITALIC;
		case 4 =>
			s.pen.attr |= UNDERLINE;
		case 7 =>
			s.pen.attr |= REVERSE;
		case 9 =>
			s.pen.attr |= STRIKE;
		case 22 =>
			s.pen.attr &= ~(BOLD | DIM);
		case 23 =>
			s.pen.attr &= ~ITALIC;
		case 24 =>
			s.pen.attr &= ~UNDERLINE;
		case 27 =>
			s.pen.attr &= ~REVERSE;
		case 29 =>
			s.pen.attr &= ~STRIKE;
		case 39 =>
			s.pen.fg = 0;
		case 49 =>
			s.pen.bg = 0;
		case 38, 48 =>
			// 38;5;n or 38;2;r;g;b
			if (i < s.nparams) {
				const kind = s.params[i];
				i += 1;
				let col = 0u32;
				if (kind == 5 && i < s.nparams) {
					col = INDEXED | (s.params[i]: u32 & 0xff);
					i += 1;
				} else if (kind == 2 && i + 2 < s.nparams) {
					col = RGB | ((s.params[i]: u32 & 0xff) << 16) | ((s.params[i + 1]: u32 & 0xff) << 8) | (s.params[i + 2]: u32 & 0xff);
					i += 3;
				} else {
					continue;
				};
				if (p == 38) {
					s.pen.fg = col;
				} else {
					s.pen.bg = col;
				};
			};
		case =>
			if (p >= 30 && p <= 37) {
				s.pen.fg = INDEXED | (p - 30): u32;
			} else if (p >= 40 && p <= 47) {
				s.pen.bg = INDEXED | (p - 40): u32;
			} else if (p >= 90 && p <= 97) {
				s.pen.fg = INDEXED | (p - 90 + 8): u32;
			} else if (p >= 100 && p <= 107) {
				s.pen.bg = INDEXED | (p - 100 + 8): u32;
			};
		};
	};
};

// ---- tests ----

fn row_text(s: *screen, y: size) str = {
	let out: []u8 = [];
	const r = line(s, y);
	let end = len(r);
	for (end > 0 && r[end - 1].ch == 0) {
		end -= 1;
	};
	for (let x = 0z; x < end; x += 1) {
		const ch = if (r[x].ch == 0) ' ': u32 else r[x].ch;
		const rs = strings::fromrunes([ch: rune])!;
		defer free(rs);
		append(out, strings::toutf8(rs)...)!;
	};
	return strings::fromutf8_unsafe(out);
};

@test fn prints_and_wraps() void = {
	let s = new(5, 3);
	defer finish(&s);
	feed(&s, strings::toutf8("abcdefg\r\nxy"));
	const a = row_text(&s, 0);
	defer free(a);
	const b = row_text(&s, 1);
	defer free(b);
	const c = row_text(&s, 2);
	defer free(c);
	assert(a == "abcde");
	assert(b == "fg");
	assert(c == "xy");
};

@test fn scrolls_into_history() void = {
	let s = new(4, 2);
	defer finish(&s);
	feed(&s, strings::toutf8("one\r\ntwo\r\nthr"));
	assert(len(s.scrollback) == 1);
	const a = row_text(&s, 0);
	defer free(a);
	assert(a == "two");
	scroll_view(&s, 1);
	const b = row_text(&s, 0);
	defer free(b);
	assert(b == "one");
};

@test fn colors_and_cursor_moves() void = {
	let s = new(10, 3);
	defer finish(&s);
	feed(&s, strings::toutf8("\x1b[31mred\x1b[0m\x1b[2;3Hx\x1b[1;38;2;1;2;3mz"));
	assert(s.cells[0].fg == (INDEXED | 1));
	assert(s.cells[1 * 10 + 2].ch == 'x');
	assert(s.cells[1 * 10 + 3].fg == (RGB | 0x010203));
	assert(s.cells[1 * 10 + 3].attr & BOLD != 0);
};

@test fn erase_and_alt_screen() void = {
	let s = new(6, 2);
	defer finish(&s);
	feed(&s, strings::toutf8("hello\x1b[1;3H\x1b[K"));
	const a = row_text(&s, 0);
	defer free(a);
	assert(a == "he");
	feed(&s, strings::toutf8("\x1b[?1049hALT\x1b[?1049l"));
	const b = row_text(&s, 0);
	defer free(b);
	assert(b == "he");
};

@test fn answers_cursor_report() void = {
	let s = new(10, 5);
	defer finish(&s);
	feed(&s, strings::toutf8("ab\x1b[6n"));
	assert(strings::fromutf8_unsafe(s.reply) == "\x1b[1;3R");
};

@test fn utf8_and_split_sequences() void = {
	let s = new(10, 2);
	defer finish(&s);
	// the euro sign split across two reads and an escape sequence split as well
	feed(&s, [0xe2, 0x82]);
	feed(&s, [0xac, 0x1b, '[']);
	feed(&s, strings::toutf8("2;1Hz"));
	assert(s.cells[0].ch == 0x20ac);
	assert(s.cells[10].ch == 'z');
};
