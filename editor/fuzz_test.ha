// Random edits and commands: the cursor must stay on character boundaries, the line table must
// match the text, and undo/redo must walk back and forth exactly.
use buffer;
use bytes;
use fmt;
use os;
use strings;
fn bad(f: str, args: fmt::field...) void = { fmt::errorfln(f, args...)!; abort("fuzz"); };

let rng: u64 = 88172645463325252;
fn rnd(n: size) size = {
	rng ^= rng << 13;
	rng ^= rng >> 7;
	rng ^= rng << 17;
	return (rng % (n: u64)): size;
};

const frags: [_]str = ["a", "b", "\n", " ", "\t", "é", "ж", "日", "😀", "{", "}", "(", ")", "\"", "'", "//", "#", "  ", "\r\n", "x y"];

fn check(e: *editor, what: str, step: size) void = {
	const data = buffer::to_bytes(&e.buf);
	defer free(data);
	assert(e.cur <= len(data) && e.anchor <= len(data), "cursor out of range");
	if (e.cur < len(data) && (data[e.cur] & 0xc0) == 0x80) {
		bad("step {} after {}: cursor inside a char", step, what);
	};
	if (e.anchor < len(data) && (data[e.anchor] & 0xc0) == 0x80) {
		bad("step {} after {}: anchor inside a char", step, what);
	};
	let n = 1z;
	for (let i = 0z; i < len(data); i += 1) {
		if (data[i] == '\n') {
			if (n >= buffer::line_count(&e.buf) || buffer::line_start(&e.buf, n) != i + 1) {
				bad("step {} after {}: line table wrong at {}", step, what, n);
			};
			n += 1;
		};
	};
	if (n != buffer::line_count(&e.buf)) {
		bad("step {} after {}: line count {} vs {}", step, what, buffer::line_count(&e.buf), n);
	};
};

@test fn fuzz() void = {
	for (let seed = 0z; seed < 200; seed += 1) {
		rng = 88172645463325252 + (seed: u64) * 7919;
		let e = new(buffer::from_bytes(strings::toutf8("")));
		defer finish(&e);
		if (rnd(3) == 0) e.crlf = true;
		for (let step = 0z; step < 250; step += 1) {
			const op = rnd(24);
			let name = "";
			switch (op) {
			case 0, 1, 2, 3 =>
				name = "insert";
				insert_text(&e, strings::toutf8(frags[rnd(len(frags))]));
			case 4 => name = "backspace"; backspace(&e);
			case 5 => name = "delete"; delete_next(&e);
			case 6 => name = "left"; move_left(&e, rnd(2) == 0);
			case 7 => name = "right"; move_right(&e, rnd(2) == 0);
			case 8 => name = "up"; move_up(&e, 1 + rnd(3), rnd(2) == 0);
			case 9 => name = "down"; move_down(&e, 1 + rnd(3), rnd(2) == 0);
			case 10 => name = "undo"; undo(&e);
			case 11 => name = "redo"; redo(&e);
			case 12 => name = "indent"; indent_lines(&e, "\t");
			case 13 => name = "dedent"; dedent_lines(&e, "    ");
			case 14 => name = "comment"; toggle_comment(&e, "//", "");
			case 15 => name = "dup"; duplicate(&e);
			case 16 => name = "moveup"; move_lines(&e, rnd(2) == 0);
			case 17 => name = "newline"; newline_indent(&e, "\t", rnd(2) == 0);
			case 18, 19 =>
				name = "type";
				type_char(&e, strings::toutf8(frags[rnd(len(frags))]), "    ", "\"'");
			case 20 => name = "bs_smart"; backspace_smart(&e);
			case 21 =>
				name = "sel";
				const total = len(buffer::to_bytes(&e.buf));
				set_selection(&e, rnd(total + 3), rnd(total + 3));
			case 22 => name = "home_end"; move_home(&e, false); move_end(&e, rnd(2) == 0);
			case =>
				name = "replace";
				replace_text(&e, 0, 0, strings::toutf8("z"));
			};
			check(&e, name, step);
		};
		const had_redo = len(e.redo_stack) > 0;
		const final = buffer::to_bytes(&e.buf);
		defer free(final);
		// undo everything must reach the empty text
		for (let i = 0z; i < 400; i += 1) undo(&e);
		const d = buffer::to_bytes(&e.buf);
		defer free(d);
		if (len(d) != 0) bad("seed {}: undo left {} bytes", seed, len(d));
		for (let i = 0z; i < 400; i += 1) redo(&e);
		const r = buffer::to_bytes(&e.buf);
		defer free(r);
		if (!had_redo && !bytes::equal(r, final)) bad("seed {}: redo differs", seed);
	};
};
