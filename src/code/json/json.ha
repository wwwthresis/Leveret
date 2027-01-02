use ascii;
use fmt;
use strconv;
use strings;
use memio;
use io;
use encoding::utf8;

// null is void, objects keep insertion order
export type field = struct { key: str, val: value };
export type object = []field;
export type value = (void | bool | f64 | str | []value | object);

export type error = !(str, size);

export fn strerror(e: error) str = e.0;

export fn finish(v: value) void = {
	match (v) {
	case let s: str =>
		free(s);
	case let a: []value =>
		for (let x .. a) finish(x);
		free(a);
	case let o: object =>
		for (let f .. o) {
			free(f.key);
			finish(f.val);
		};
		free(o);
	case => void;
	};
};

// borrowed lookup, nothing to free
export fn get(v: value, key: str) value = {
	match (v) {
	case let o: object =>
		for (let f .. o) if (f.key == key) return f.val;
	case => void;
	};
	return void;
};

export fn at(v: value, i: size) value = {
	match (v) {
	case let a: []value =>
		if (i < len(a)) return a[i];
	case => void;
	};
	return void;
};

export fn as_str(v: value) (str | void) = match (v) {
case let s: str => yield s;
case => yield void;
};

export fn as_int(v: value) (i64 | void) = match (v) {
case let f: f64 => yield f: i64;
case => yield void;
};

export fn as_array(v: value) ([]value | void) = match (v) {
case let a: []value => yield a;
case => yield void;
};

// ---- encode ----

export fn encode(v: value) str = {
	let buf = memio::dynamic();
	write(&buf, v);
	return memio::string(&buf)!;
};

fn write(out: io::handle, v: value) void = {
	match (v) {
	case void =>
		fmt::fprint(out, "null")!;
	case let b: bool =>
		fmt::fprint(out, if (b) "true" else "false")!;
	case let f: f64 =>
		if (f == (f: i64): f64) {
			fmt::fprintf(out, "{}", f: i64)!;
		} else {
			fmt::fprintf(out, "{}", f)!;
		};
	case let s: str =>
		write_str(out, s);
	case let a: []value =>
		fmt::fprint(out, "[")!;
		for (let i = 0z; i < len(a); i += 1) {
			if (i > 0) fmt::fprint(out, ",")!;
			write(out, a[i]);
		};
		fmt::fprint(out, "]")!;
	case let o: object =>
		fmt::fprint(out, "{")!;
		for (let i = 0z; i < len(o); i += 1) {
			if (i > 0) fmt::fprint(out, ",")!;
			write_str(out, o[i].key);
			fmt::fprint(out, ":")!;
			write(out, o[i].val);
		};
		fmt::fprint(out, "}")!;
	};
};

fn write_str(out: io::handle, s: str) void = {
	fmt::fprint(out, "\"")!;
	let it = strings::iter(s);
	for (true) {
		let r = match (strings::next(&it)) {
		case done => break;
		case let r: rune => yield r;
		};
		switch (r) {
		case '"' => fmt::fprint(out, "\\\"")!;
		case '\\' => fmt::fprint(out, "\\\\")!;
		case '\n' => fmt::fprint(out, "\\n")!;
		case '\r' => fmt::fprint(out, "\\r")!;
		case '\t' => fmt::fprint(out, "\\t")!;
		case =>
			if ((r: u32) < 0x20) {
				fmt::fprintf(out, "\\u{:.4x}", r: u32)!;
			} else {
				fmt::fprint(out, strings::fromrunes([r])!)!;
			};
		};
	};
	fmt::fprint(out, "\"")!;
};

// ---- decode ----

type parser = struct { src: []u8, pos: size };

export fn decode(src: str) (value | error) = {
	let p = parser { src = strings::toutf8(src), pos = 0 };
	let v = parse_value(&p, 0)?;
	skip_ws(&p);
	if (p.pos != len(p.src)) {
		finish(v);
		return ("trailing data", p.pos);
	};
	return v;
};

fn skip_ws(p: *parser) void = {
	for (p.pos < len(p.src)) {
		switch (p.src[p.pos]) {
		case ' ', '\t', '\n', '\r' => p.pos += 1;
		case => break;
		};
	};
};

fn lit(p: *parser, word: str) bool = {
	let w = strings::toutf8(word);
	if (p.pos + len(w) > len(p.src)) return false;
	for (let i = 0z; i < len(w); i += 1) {
		if (p.src[p.pos + i] != w[i]) return false;
	};
	p.pos += len(w);
	return true;
};

// depth cap keeps a hostile server from blowing the stack
fn parse_value(p: *parser, depth: size) (value | error) = {
	if (depth > 128) return ("nested too deep", p.pos);
	skip_ws(p);
	if (p.pos >= len(p.src)) return ("unexpected end", p.pos);
	switch (p.src[p.pos]) {
	case '{' =>
		p.pos += 1;
		let o: object = [];
		skip_ws(p);
		if (p.pos < len(p.src) && p.src[p.pos] == '}') {
			p.pos += 1;
			return o;
		};
		for (true) {
			skip_ws(p);
			if (p.pos >= len(p.src) || p.src[p.pos] != '"') {
				finish(o);
				return ("expected key", p.pos);
			};
			let k = match (parse_str(p)) {
			case let s: str => yield s;
			case let e: error =>
				finish(o);
				return e;
			};
			skip_ws(p);
			if (p.pos >= len(p.src) || p.src[p.pos] != ':') {
				free(k);
				finish(o);
				return ("expected ':'", p.pos);
			};
			p.pos += 1;
			let v = match (parse_value(p, depth + 1)) {
			case let v: value => yield v;
			case let e: error =>
				free(k);
				finish(o);
				return e;
			};
			append(o, field { key = k, val = v })!;
			skip_ws(p);
			if (p.pos >= len(p.src)) {
				finish(o);
				return ("unexpected end", p.pos);
			};
			let c = p.src[p.pos];
			p.pos += 1;
			if (c == '}') break;
			if (c != ',') {
				finish(o);
				return ("expected ',' or '}'", p.pos);
			};
		};
		return o;
	case '[' =>
		p.pos += 1;
		let a: []value = [];
		skip_ws(p);
		if (p.pos < len(p.src) && p.src[p.pos] == ']') {
			p.pos += 1;
			return a;
		};
		for (true) {
			let v = match (parse_value(p, depth + 1)) {
			case let v: value => yield v;
			case let e: error =>
				finish(a);
				return e;
			};
			append(a, v)!;
			skip_ws(p);
			if (p.pos >= len(p.src)) {
				finish(a);
				return ("unexpected end", p.pos);
			};
			let c = p.src[p.pos];
			p.pos += 1;
			if (c == ']') break;
			if (c != ',') {
				finish(a);
				return ("expected ',' or ']'", p.pos);
			};
		};
		return a;
	case '"' =>
		return parse_str(p)?;
	case 't' =>
		if (lit(p, "true")) return true;
		return ("bad literal", p.pos);
	case 'f' =>
		if (lit(p, "false")) return false;
		return ("bad literal", p.pos);
	case 'n' =>
		if (lit(p, "null")) return void;
		return ("bad literal", p.pos);
	case =>
		return parse_num(p);
	};
};

fn parse_num(p: *parser) (value | error) = {
	let start = p.pos;
	for (p.pos < len(p.src)) {
		let c = p.src[p.pos];
		if (!(ascii::isdigit(c: rune) || c == '-' || c == '+' || c == '.' || c == 'e' || c == 'E')) break;
		p.pos += 1;
	};
	if (p.pos == start) return ("unexpected character", start);
	let s = match (strings::fromutf8(p.src[start..p.pos])) {
	case let s: str => yield s;
	case => return ("bad number", start);
	};
	match (strconv::stof64(s)) {
	case let f: f64 => return f;
	case => return ("bad number", start);
	};
};

fn hex4(p: *parser) (u32 | error) = {
	if (p.pos + 4 > len(p.src)) return ("bad escape", p.pos);
	let n = 0u32;
	for (let i = 0z; i < 4; i += 1) {
		let c = p.src[p.pos + i];
		if (!ascii::isxdigit(c: rune)) return ("bad escape", p.pos);
		let d: u32 = if (c <= '9') c - '0' else if (c >= 'a') c - 'a' + 10 else c - 'A' + 10;
		n = n << 4 | d;
	};
	p.pos += 4;
	return n;
};

fn parse_str(p: *parser) (str | error) = {
	p.pos += 1; // opening quote
	let out: []u8 = [];
	for (true) {
		if (p.pos >= len(p.src)) {
			free(out);
			return ("unterminated string", p.pos);
		};
		let c = p.src[p.pos];
		p.pos += 1;
		if (c == '"') break;
		if (c != '\\') {
			append(out, c)!;
			continue;
		};
		if (p.pos >= len(p.src)) {
			free(out);
			return ("unterminated string", p.pos);
		};
		let e = p.src[p.pos];
		p.pos += 1;
		switch (e) {
		case 'n' => append(out, '\n')!;
		case 't' => append(out, '\t')!;
		case 'r' => append(out, '\r')!;
		case 'b' => append(out, 8u8)!;
		case 'f' => append(out, 12u8)!;
		case '"', '\\', '/' => append(out, e)!;
		case 'u' =>
			let cp = match (hex4(p)) {
			case let n: u32 => yield n;
			case let er: error =>
				free(out);
				return er;
			};
			// surrogate pair
			if (cp >= 0xd800 && cp < 0xdc00 && p.pos + 1 < len(p.src)
					&& p.src[p.pos] == '\\' && p.src[p.pos + 1] == 'u') {
				p.pos += 2;
				let lo = match (hex4(p)) {
				case let n: u32 => yield n;
				case let er: error =>
					free(out);
					return er;
				};
				cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00);
			};
			let r = if (cp > 0x10ffff || (cp >= 0xd800 && cp < 0xe000)) '?' else cp: rune;
			let enc = utf8::encoderune(r);
			append(out, enc...)!;
		case =>
			free(out);
			return ("bad escape", p.pos);
		};
	};
	match (strings::fromutf8(out)) {
	case let s: str =>
		let d = strings::dup(s)!;
		free(out);
		return d;
	case =>
		free(out);
		return ("invalid utf-8", p.pos);
	};
};

@test fn roundtrip() void = {
	let v = decode(`{"a":[1,2.5,true,null,"x\ny"],"b":{"c":"é😀"}}`)!;
	defer finish(v);
	assert(as_int(at(get(v, "a"), 0)) as i64 == 1);
	assert(as_str(at(get(v, "a"), 4)) as str == "x\ny");
	assert(as_str(get(get(v, "b"), "c")) as str == "é😀");
	let s = encode(v);
	defer free(s);
	let w = decode(s)!;
	defer finish(w);
	assert(as_str(at(get(w, "a"), 4)) as str == "x\ny");
	assert(as_int(at(get(w, "a"), 3)) is void);
};

@test fn rejects_garbage() void = {
	assert(decode("{\"a\":") is error);
	assert(decode("[1,]") is error);
	assert(decode("1 2") is error);
	assert(decode("\"abc") is error);
};
