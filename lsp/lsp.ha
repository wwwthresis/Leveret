use ascii;
use bytes;
use encoding::utf8;
use fmt;
use fs;
use io;
use json;
use os;
use os::exec;
use time;
use strconv;
use strings;
use unix;

// LEVERET_LSP_LOG=/path/file records every message, for debugging servers.
let logfile: (io::file | void) = void;
let log_checked = false;

fn trace(dir: str, body: str) void = {
	if (!log_checked) {
		log_checked = true;
		match (os::getenv("LEVERET_LSP_LOG")) {
		case let p: str =>
			match (os::create(p, 0o644, fs::flag::WRONLY | fs::flag::APPEND)) {
			case let f: io::file => logfile = f;
			case => void;
			};
		case void => void;
		};
	};
	match (logfile) {
	case let f: io::file =>
		match (fmt::fprintfln(f, "{} {}", dir, body)) { case => void; };
	case void => void;
	};
};

export type error = !str;

export fn strerror(e: error) str = e: str;

export type diag = struct {
	line: uint,
	col: uint,
	end_line: uint,
	end_col: uint,
	// 1 error, 2 warning, 3 info, 4 hint
	severity: u8,
	message: str,
};

export type diagnostics = struct { path: str, items: []diag };
export type hover = struct { token: u64, text: str };
export type location = struct { token: u64, path: str, line: uint, col: uint };

export type item = struct {
	label: str,
	text: str,
	detail: str,
	// server's ordering key
	sort: str,
	kind: u8,
};

export type completion = struct { token: u64, items: []item };

// the server answered "nothing here"
export type nothing = struct { token: u64 };

export type place = struct { path: str, line: uint };
// Empty places: the server does not know the symbol, or could not answer.
export type references = struct { token: u64, places: []place };

export type event = (diagnostics | hover | location | completion | references | nothing);

export type kind = enum u8 { INIT, HOVER, DEFINITION, COMPLETION, REFERENCES, SHUTDOWN };
export type pending = struct { id: i64, kind: kind, token: u64 };

export type client = struct {
	lang: str,
	name: str,
	root: str,
	in_fd: int,
	out_fd: int,
	pid: int,
	ready: bool,
	dead: bool,
	next_id: i64,
	inbuf: []u8,
	outbuf: []u8,
	// holds everything but `initialize` until the handshake is done
	early: []str,
	waiting: []pending,
	events: []event,
};

// ---- paths and uris ----

export fn path_to_uri(path: str) str = {
	let out: []u8 = [];
	append(out, strings::toutf8("file://")...)!;
	for (let b .. strings::toutf8(path)) {
		if (ascii::isalnum(b: rune) || b == '-' || b == '.' || b == '_' || b == '~' || b == '/') {
			append(out, b)!;
		} else {
			let h = fmt::asprintf("%{:.2X}", b)!;
			defer free(h);
			append(out, strings::toutf8(h)...)!;
		};
	};
	return strings::fromutf8(out)!;
};

export fn uri_to_path(uri: str) (str | void) = {
	if (!strings::hasprefix(uri, "file://")) return;
	let src = strings::toutf8(strings::sub(uri, 7, strings::end));
	let out: []u8 = [];
	let i = 0z;
	for (i < len(src)) {
		if (src[i] == '%' && i + 2 < len(src) + 0 && ascii::isxdigit(src[i + 1]: rune)
				&& ascii::isxdigit(src[i + 2]: rune)) {
			let h = strings::fromutf8(src[i + 1..i + 3])!;
			append(out, strconv::stou8(h, strconv::base::HEX)!)!;
			i += 3;
		} else {
			append(out, src[i])!;
			i += 1;
		};
	};
	match (strings::fromutf8(out)) {
	case let s: str =>
		let d = strings::dup(s)!;
		free(out);
		return d;
	case =>
		free(out);
		return;
	};
};

// ---- utf-16 columns ----

// LSP counts columns in UTF-16 units, the buffer in bytes.
export fn utf16_col(line: []u8, byte_col: size) uint = {
	let n = 0u;
	let i = 0z;
	for (i < len(line) && i < byte_col) {
		let b = line[i];
		let w: size = if (b < 0x80) 1 else if (b < 0xe0) 2 else if (b < 0xf0) 3 else 4;
		n += if (w == 4) 2 else 1;
		i += w;
	};
	return n;
};

export fn byte_col(line: []u8, col: uint) size = {
	let n = 0u;
	let i = 0z;
	for (i < len(line) && n < col) {
		let b = line[i];
		let w: size = if (b < 0x80) 1 else if (b < 0xe0) 2 else if (b < 0xf0) 3 else 4;
		n += if (w == 4) 2 else 1;
		i += w;
	};
	return if (i > len(line)) len(line) else i;
};

// ---- server table ----

// File extension to LSP language id.
export fn language_id(path: str) str = {
	let dot = match (strings::rindex(path, '.')) {
	case let i: size => yield i;
	case => return "";
	};
	// rindex gives a byte offset, strings::sub counts runes
	let ext = strings::fromutf8_unsafe(strings::toutf8(path)[dot + 1..]);
	switch (ext) {
	case "rs" => return "rust";
	case "py", "pyi" => return "python";
	case "go" => return "go";
	case "c", "h" => return "c";
	case "cc", "cpp", "cxx", "hpp", "hh" => return "cpp";
	case "js", "mjs", "cjs", "jsx" => return "javascript";
	case "ts", "tsx" => return "typescript";
	case "lua" => return "lua";
	case "zig" => return "zig";
	case "ha" => return "hare";
	case "sh", "bash" => return "shellscript";
	case "json" => return "json";
	case => return "";
	};
};

// Candidate commands for a language, best first.
export fn candidates(lang: str) [][]str = {
	let out: [][]str = [];
	switch (lang) {
	case "rust" => out = add(out, ["rust-analyzer"]);
	case "python" =>
		out = add(out, ["pyright-langserver", "--stdio"]);
		out = add(out, ["basedpyright-langserver", "--stdio"]);
		out = add(out, ["pylsp"]);
		out = add(out, ["jedi-language-server"]);
	case "go" => out = add(out, ["gopls"]);
	case "c", "cpp" =>
		out = add(out, ["clangd"]);
		out = add(out, ["ccls"]);
	case "javascript", "typescript" =>
		out = add(out, ["typescript-language-server", "--stdio"]);
		out = add(out, ["vtsls", "--stdio"]);
	case "lua" => out = add(out, ["lua-language-server"]);
	case "zig" => out = add(out, ["zls"]);
	case "shellscript" => out = add(out, ["bash-language-server", "start"]);
	case "json" => out = add(out, ["vscode-json-language-server", "--stdio"]);
	case => void;
	};
	return out;
};

fn add(out: [][]str, argv: []str) [][]str = {
	let a: []str = [];
	for (let s .. argv) append(a, strings::dup(s)!)!;
	append(out, a)!;
	return out;
};

export fn free_argv(v: [][]str) void = {
	for (let a .. v) {
		for (let s .. a) free(s);
		free(a);
	};
	free(v);
};

// First installed server for the language, or an explicit command line.
// The result is owned by the caller.
export fn find_server(lang: str, override: str) ([]str | void) = {
	if (len(override) > 0) {
		let a: []str = [];
		let it = strings::tokenize(override, " ");
		for (true) {
			match (strings::next_token(&it)) {
			case let t: str =>
				if (len(t) > 0) append(a, strings::dup(t)!)!;
			case done => break;
			};
		};
		if (len(a) == 0) return;
		return a;
	};
	let all = candidates(lang);
	defer free_argv(all);
	for (let c .. all) {
		match (exec::lookup(c[0])) {
		case str =>
			let a: []str = [];
			for (let s .. c) append(a, strings::dup(s)!)!;
			return a;
		case => void;
		};
	};
	return;
};

// ---- process ----

export fn start(argv: []str, root: str, lang: str) (client | error) = {
	if (len(argv) == 0) return "no command";
	let (sin_r, sin_w) = exec::pipe();
	let (sout_r, sout_w) = exec::pipe();
	let cmd = match (exec::cmd(argv[0], argv[1..]...)) {
	case let c: exec::command => yield c;
	case =>
		io::close(sin_r)!; io::close(sin_w)!;
		io::close(sout_r)!; io::close(sout_w)!;
		return "cannot run server";
	};
	exec::addfile(&cmd, os::stdin_file, sin_r)!;
	exec::addfile(&cmd, os::stdout_file, sout_w)!;
	// with a log requested, keep the server's stderr next to it
	match (os::getenv("LEVERET_LSP_LOG")) {
	case let p: str =>
		const ep = fmt::asprintf("{}.stderr", p)!;
		defer free(ep);
		match (os::create(ep, 0o644, fs::flag::WRONLY | fs::flag::APPEND)) {
		case let f: io::file =>
			exec::addfile(&cmd, os::stderr_file, f)!;
		case =>
			exec::addfile(&cmd, os::stderr_file, exec::nullfd)!;
		};
	case void =>
		exec::addfile(&cmd, os::stderr_file, exec::nullfd)!;
	};
	if (len(root) > 0) exec::chdir(&cmd, root);
	let proc = match (exec::start(&cmd)) {
	case let p: exec::process => yield p;
	case =>
		io::close(sin_r)!; io::close(sin_w)!;
		io::close(sout_r)!; io::close(sout_w)!;
		return "cannot start server";
	};
	io::close(sin_r)!;
	io::close(sout_w)!;

	let c = client {
		lang = strings::dup(lang)!,
		name = strings::dup(argv[0])!,
		root = strings::dup(root)!,
		in_fd = sin_w: int,
		out_fd = sout_r: int,
		pid = proc: int,
		next_id = 1,
		...
	};
	nonblock(c.in_fd);
	nonblock(c.out_fd);

	let uri = path_to_uri(root);
	defer free(uri);
	let q = json::encode(uri);
	defer free(q);
	let name = json::encode(basename(root));
	defer free(name);
	let params = fmt::asprintf(
		`{{"processId":null,"clientInfo":{{"name":"Leveret"}},"rootUri":{},`
		`"workspaceFolders":[{{"uri":{},"name":{}}}],`
		`"capabilities":{{"general":{{"positionEncodings":["utf-16"]}},`
		`"textDocument":{{"synchronization":{{"didSave":true}},`
		`"publishDiagnostics":{{}},`
		`"hover":{{"contentFormat":["plaintext","markdown"]}},`
		`"definition":{{}},`
		`"completion":{{"completionItem":{{"snippetSupport":false}}}}}},`
		`"workspace":{{"workspaceFolders":true}}}}}}`,
		q, q, name)!;
	defer free(params);
	request(&c, kind::INIT, "initialize", params, 0, true);
	return c;
};

fn basename(p: str) str = match (strings::rindex(p, '/')) {
case let i: size => yield strings::fromutf8_unsafe(strings::toutf8(p)[i + 1..]);
case => yield p;
};

// libc is used directly: rt's syscall wrappers differ between Hare builds.
@symbol("fcntl") fn fcntl(fd: int, cmd: int, arg: int) int;
@symbol("read") fn c_read(fd: int, buf: *opaque, n: size) i64;
@symbol("write") fn c_write(fd: int, buf: *const opaque, n: size) i64;
@symbol("waitpid") fn waitpid(pid: int, status: *int, options: int) int;
@symbol("kill") fn kill(pid: int, sig: int) int;
@symbol("close") fn c_close(fd: int) int;
@symbol("__errno_location") fn errno_loc() *int;

def F_GETFL: int = 3;
def F_SETFL: int = 4;
def O_NONBLOCK: int = 0o4000;
def EAGAIN: int = 11;
def EINTR: int = 4;
def WNOHANG: int = 1;
def SIGTERM: int = 15;

fn would_block() bool = *errno_loc() == EAGAIN || *errno_loc() == EINTR;

fn nonblock(fd: int) void = {
	const fl = fcntl(fd, F_GETFL, 0);
	if (fl >= 0) fcntl(fd, F_SETFL, fl | O_NONBLOCK);
};

export fn finish(c: *client) void = {
	free(c.lang);
	free(c.name);
	free(c.root);
	free(c.inbuf);
	free(c.outbuf);
	for (let s .. c.early) free(s);
	free(c.early);
	free(c.waiting);
	for (let e .. c.events) finish_event(e);
	free(c.events);
};

export fn finish_event(e: event) void = {
	match (e) {
	case let d: diagnostics =>
		free(d.path);
		for (let i .. d.items) free(i.message);
		free(d.items);
	case let h: hover =>
		free(h.text);
	case let l: location =>
		free(l.path);
	case let c: completion =>
		for (let i .. c.items) {
			free(i.label);
			free(i.text);
			free(i.detail);
			free(i.sort);
		};
		free(c.items);
	case let r: references =>
		for (let p .. r.places) free(p.path);
		free(r.places);
	case nothing => void;
	};
};

// Asks the server to quit and drops the pipes.
export fn stop(c: *client) void = {
	if (!c.dead && c.ready) {
		let id = c.next_id;
		c.next_id += 1;
		send(c, fmt::asprintf(`{{"jsonrpc":"2.0","id":{},"method":"shutdown"}}`, id)!);
		send(c, strings::dup(`{"jsonrpc":"2.0","method":"exit"}`)!);
		flush(c);
	};
	if (!c.dead) {
		kill(c.pid, SIGTERM);
		let st = 0;
		waitpid(c.pid, &st, WNOHANG);
	};
	c_close(c.in_fd);
	c_close(c.out_fd);
	c.dead = true;
};

// ---- sending ----

// Takes ownership of body.
fn send(c: *client, body: str) void = {
	defer free(body);
	if (c.dead) return;
	trace("->", body);
	let hdr = fmt::asprintf("Content-Length: {}\r\n\r\n", len(body))!;
	defer free(hdr);
	append(c.outbuf, strings::toutf8(hdr)...)!;
	append(c.outbuf, strings::toutf8(body)...)!;
	flush(c);
};

fn flush(c: *client) void = {
	for (len(c.outbuf) > 0) {
		const n = c_write(c.in_fd, c.outbuf: *[*]u8: *const opaque, len(c.outbuf));
		if (n >= 0) {
			delete(c.outbuf[..n: size]);
			continue;
		};
		if (!would_block()) {
			c.dead = true;
			free(c.outbuf);
			c.outbuf = [];
		};
		return;
	};
};

fn queue(c: *client, body: str) void = {
	if (c.ready) {
		send(c, body);
	} else {
		append(c.early, body)!;
	};
};

fn request(c: *client, k: kind, method: str, params: str, token: u64, now: bool) void = {
	let id = c.next_id;
	c.next_id += 1;
	append(c.waiting, pending { id = id, kind = k, token = token })!;
	let body = fmt::asprintf(
		`{{"jsonrpc":"2.0","id":{},"method":"{}","params":{}}}`, id, method, params)!;
	if (now) send(c, body) else queue(c, body);
};

fn notify(c: *client, method: str, params: str) void = {
	let body = fmt::asprintf(`{{"jsonrpc":"2.0","method":"{}","params":{}}}`, method, params)!;
	queue(c, body);
};

// Text as valid UTF-8: stray bytes become U+FFFD. A file in another encoding is still sent to
// the server, instead of taking the editor down.
fn lossy(text: []u8) str = {
	let out: []u8 = [];
	let d = utf8::decode(text);
	for (true) {
		const start = d.offs;
		match (utf8::next(&d)) {
		case rune =>
			append(out, text[start..d.offs]...)!;
		case done =>
			break;
		case utf8::invalid =>
			append(out, [0xef, 0xbf, 0xbd]...)!;
			// the decoder skips the byte that gave it away too; that one may be fine
			d.offs = start + 1;
		case utf8::more =>
			append(out, [0xef, 0xbf, 0xbd]...)!;
			d.offs = start + 1;
		};
	};
	// every byte in out is a whole character or U+FFFD
	return strings::fromutf8_unsafe(out);
};

export fn open(c: *client, path: str, text: []u8) void = {
	let uri = path_to_uri(path);
	defer free(uri);
	let u = json::encode(uri);
	defer free(u);
	const clean = lossy(text);
	defer free(clean);
	let t = json::encode(clean: json::value);
	defer free(t);
	let l = json::encode(c.lang);
	defer free(l);
	let p = fmt::asprintf(
		`{{"textDocument":{{"uri":{},"languageId":{},"version":1,"text":{}}}}}`, u, l, t)!;
	defer free(p);
	notify(c, "textDocument/didOpen", p);
};

export fn change(c: *client, path: str, version: u32, text: []u8) void = {
	let uri = path_to_uri(path);
	defer free(uri);
	let u = json::encode(uri);
	defer free(u);
	const clean = lossy(text);
	defer free(clean);
	let t = json::encode(clean: json::value);
	defer free(t);
	let p = fmt::asprintf(
		`{{"textDocument":{{"uri":{},"version":{}}},"contentChanges":[{{"text":{}}}]}}`,
		u, version, t)!;
	defer free(p);
	notify(c, "textDocument/didChange", p);
};

export fn save(c: *client, path: str) void = simple(c, "textDocument/didSave", path);
export fn close(c: *client, path: str) void = simple(c, "textDocument/didClose", path);

fn simple(c: *client, method: str, path: str) void = {
	let uri = path_to_uri(path);
	defer free(uri);
	let u = json::encode(uri);
	defer free(u);
	let p = fmt::asprintf(`{{"textDocument":{{"uri":{}}}}}`, u)!;
	defer free(p);
	notify(c, method, p);
};

fn at_params(path: str, line: uint, col: uint) str = {
	let uri = path_to_uri(path);
	defer free(uri);
	let u = json::encode(uri);
	defer free(u);
	return fmt::asprintf(
		`{{"textDocument":{{"uri":{}}},"position":{{"line":{},"character":{}}}}}`,
		u, line, col)!;
};

export fn hover_at(c: *client, path: str, line: uint, col: uint, token: u64) void = {
	let p = at_params(path, line, col);
	defer free(p);
	request(c, kind::HOVER, "textDocument/hover", p, token, false);
};

export fn definition_at(c: *client, path: str, line: uint, col: uint, token: u64) void = {
	let p = at_params(path, line, col);
	defer free(p);
	request(c, kind::DEFINITION, "textDocument/definition", p, token, false);
};

export fn completion_at(c: *client, path: str, line: uint, col: uint, token: u64) void = {
	let p = at_params(path, line, col);
	defer free(p);
	request(c, kind::COMPLETION, "textDocument/completion", p, token, false);
};

// Every use of the symbol at this position, the declaration included.
export fn references_at(c: *client, path: str, line: uint, col: uint, token: u64) void = {
	const at = at_params(path, line, col);
	defer free(at);
	// splice the context in before the closing brace
	const head = strings::fromutf8_unsafe(strings::toutf8(at)[..len(strings::toutf8(at)) - 1]);
	const full = fmt::asprintf(`{},"context":{{"includeDeclaration":true}}}}`, head)!;
	defer free(full);
	request(c, kind::REFERENCES, "textDocument/references", full, token, false);
};

// ---- receiving ----

// Drains the pipe and decodes whatever arrived. Never blocks.
export fn poll(c: *client) void = {
	if (c.dead) return;
	flush(c);
	let buf: [16384]u8 = [0...];
	for (true) {
		const n = c_read(c.out_fd, &buf: *[*]u8, len(buf));
		if (n > 0) {
			append(c.inbuf, buf[..n: size]...)!;
			continue;
		};
		if (n == 0 || !would_block()) c.dead = true;
		break;
	};
	for (parse_one(c)) void;
};

fn parse_one(c: *client) bool = {
	const sep = strings::toutf8("\r\n\r\n");
	let end = match (bytes::index(c.inbuf, sep)) {
	case let i: size => yield i;
	case => return false;
	};
	let hdr = match (strings::fromutf8(c.inbuf[..end])) {
	case let h: str => yield h;
	case =>
		// not a header at all, resync past it
		delete(c.inbuf[..end + len(sep)]);
		return true;
	};
	let n = 0z;
	let it = strings::tokenize(hdr, "\r\n");
	for (true) {
		let line = match (strings::next_token(&it)) {
		case let l: str => yield l;
		case done => break;
		};
		const lower = ascii::strlower(line)!;
		defer free(lower);
		if (strings::hasprefix(lower, "content-length:")) {
			let v = strings::trim(strings::sub(line, 15, strings::end));
			n = match (strconv::stoz(v)) {
			case let z: size => yield z;
			case => yield 0;
			};
		};
	};
	let body_at = end + len(sep);
	if (n == 0) {
		// garbage header, resync past it
		delete(c.inbuf[..body_at]);
		return true;
	};
	if (len(c.inbuf) < body_at + n) return false;
	match (strings::fromutf8(c.inbuf[body_at..body_at + n])) {
	case let s: str =>
		trace("<-", s);
		match (json::decode(s)) {
		case let v: json::value =>
			handle(c, v);
			json::finish(v);
		case json::error => void;
		};
	case => void;
	};
	delete(c.inbuf[..body_at + n]);
	return true;
};

fn handle(c: *client, msg: json::value) void = {
	let method = json::as_str(json::get(msg, "method"));
	let idv = json::get(msg, "id");
	if (method is str) {
		let m = method as str;
		if (idv is void) {
			notification(c, m, json::get(msg, "params"));
		} else {
			server_request(c, m, idv, json::get(msg, "params"));
		};
		return;
	};
	match (json::as_int(idv)) {
	case let id: i64 =>
		for (let i = 0z; i < len(c.waiting); i += 1) {
			if (c.waiting[i].id != id) continue;
			let p = c.waiting[i];
			delete(c.waiting[i]);
			answer(c, p, json::get(msg, "result"));
			break;
		};
	case => void;
	};
};

// Servers insist on answers to their own requests (registerCapability and friends).
fn server_request(c: *client, method: str, id: json::value, params: json::value) void = {
	let idtxt = json::encode(id);
	defer free(idtxt);
	let result = "null";
	let owned = "";
	if (method == "workspace/configuration") {
		let items = match (json::as_array(json::get(params, "items"))) {
		case let a: []json::value => yield len(a);
		case => yield 0z;
		};
		let parts: []u8 = [];
		defer free(parts);
		append(parts, '[')!;
		for (let i = 0z; i < items; i += 1) {
			if (i > 0) append(parts, ',')!;
			append(parts, strings::toutf8("null")...)!;
		};
		append(parts, ']')!;
		owned = strings::dup(strings::fromutf8(parts) as str)!;
		result = owned;
	};
	send(c, fmt::asprintf(`{{"jsonrpc":"2.0","id":{},"result":{}}}`, idtxt, result)!);
	if (len(owned) > 0) free(owned);
};

fn notification(c: *client, method: str, params: json::value) void = {
	if (method != "textDocument/publishDiagnostics") return;
	let path = match (json::as_str(json::get(params, "uri"))) {
	case let u: str =>
		yield match (uri_to_path(u)) {
		case let p: str => yield p;
		case => return;
		};
	case => return;
	};
	let items: []diag = [];
	match (json::as_array(json::get(params, "diagnostics"))) {
	case let a: []json::value =>
		for (let d .. a) {
			let r = json::get(d, "range");
			let s = json::get(r, "start");
			let e = json::get(r, "end");
			append(items, diag {
				line = num(json::get(s, "line")),
				col = num(json::get(s, "character")),
				end_line = num(json::get(e, "line")),
				end_col = num(json::get(e, "character")),
				severity = match (json::as_int(json::get(d, "severity"))) {
				case let n: i64 => yield n: u8;
				case => yield 1;
				},
				message = match (json::as_str(json::get(d, "message"))) {
				case let m: str => yield strings::dup(m)!;
				case => yield strings::dup("")!;
				},
			})!;
		};
	case => void;
	};
	append(c.events, diagnostics { path = path, items = items })!;
};

fn num(v: json::value) uint = match (json::as_int(v)) {
case let n: i64 => yield if (n < 0) 0 else n: uint;
case => yield 0;
};

fn answer(c: *client, p: pending, result: json::value) void = {
	switch (p.kind) {
	case kind::INIT =>
		c.ready = true;
		match (json::as_str(json::get(json::get(result, "serverInfo"), "name"))) {
		case let n: str =>
			free(c.name);
			c.name = strings::dup(n)!;
		case => void;
		};
		send(c, strings::dup(`{"jsonrpc":"2.0","method":"initialized","params":{}}`)!);
		let early = c.early;
		c.early = [];
		for (let m .. early) send(c, m);
		free(early);
	case kind::HOVER =>
		let t = hover_text(json::get(result, "contents"));
		if (len(t) == 0) {
			free(t);
			append(c.events, nothing { token = p.token })!;
		} else {
			append(c.events, hover { token = p.token, text = t })!;
		};
	case kind::DEFINITION =>
		let loc: json::value = result;
		match (json::as_array(result)) {
		case let a: []json::value =>
			loc = if (len(a) > 0) a[0] else void;
		case => void;
		};
		let uri = match (json::as_str(json::get(loc, "uri"))) {
		case let u: str => yield u;
		case => yield match (json::as_str(json::get(loc, "targetUri"))) {
			case let u: str => yield u;
			case => yield "";
			};
		};
		let range = json::get(loc, "range");
		if (range is void) range = json::get(loc, "targetSelectionRange");
		let start = json::get(range, "start");
		match (uri_to_path(uri)) {
		case let path: str =>
			append(c.events, location {
				token = p.token, path = path,
				line = num(json::get(start, "line")),
				col = num(json::get(start, "character")),
			})!;
		case =>
			append(c.events, nothing { token = p.token })!;
		};
	case kind::REFERENCES =>
		let places: []place = [];
		match (json::as_array(result)) {
		case let a: []json::value =>
			for (let loc .. a) {
				const uri = match (json::as_str(json::get(loc, "uri"))) {
				case let u: str => yield u;
				case => continue;
				};
				match (uri_to_path(uri)) {
				case let path: str =>
					const start = json::get(json::get(loc, "range"), "start");
					append(places, place { path = path, line = num(json::get(start, "line")) })!;
				case => void;
				};
			};
		case => void;
		};
		append(c.events, references { token = p.token, places = places })!;
	case kind::COMPLETION =>
		let list: []json::value = [];
		match (json::as_array(result)) {
		case let a: []json::value => list = a;
		case => match (json::as_array(json::get(result, "items"))) {
			case let a: []json::value => list = a;
			case => void;
			};
		};
		let out: []item = [];
		for (let x .. list) {
			if (len(out) >= 200) break;
			let label = match (json::as_str(json::get(x, "label"))) {
			case let l: str => yield l;
			case => continue;
			};
			let ins = label;
			// snippets are off, but some servers send them anyway
			let fmtkind = json::as_int(json::get(x, "insertTextFormat"));
			if (!(fmtkind is i64) || fmtkind as i64 != 2) {
				match (json::as_str(json::get(json::get(x, "textEdit"), "newText"))) {
				case let t: str => ins = t;
				case => match (json::as_str(json::get(x, "insertText"))) {
					case let t: str => ins = t;
					case => void;
					};
				};
			};
			append(out, item {
				label = strings::dup(label)!,
				text = strings::dup(ins)!,
				detail = match (json::as_str(json::get(x, "detail"))) {
				case let d: str => yield strings::dup(d)!;
				case => yield strings::dup("")!;
				},
				sort = match (json::as_str(json::get(x, "sortText"))) {
				case let t: str => yield strings::dup(t)!;
				case => yield strings::dup(label)!;
				},
				kind = match (json::as_int(json::get(x, "kind"))) {
				case let n: i64 => yield n: u8;
				case => yield 0;
				},
			})!;
		};
		// insertion sort: at most 200 items
		for (let i = 1z; i < len(out); i += 1) {
			let j = i;
			for (j > 0 && strings::compare(out[j - 1].sort, out[j].sort) > 0) {
				const t = out[j - 1];
				out[j - 1] = out[j];
				out[j] = t;
				j -= 1;
			};
		};
		append(c.events, completion { token = p.token, items = out })!;
	case kind::SHUTDOWN => void;
	};
};

// MarkedString | MarkedString[] | MarkupContent, flattened to plain text.
fn hover_text(v: json::value) str = {
	match (v) {
	case let s: str =>
		return strings::dup(s)!;
	case let a: []json::value =>
		let parts: []str = [];
		defer {
			for (let p .. parts) free(p);
			free(parts);
		};
		for (let x .. a) {
			let t = hover_text(x);
			if (len(t) == 0) {
				free(t);
				continue;
			};
			append(parts, t)!;
		};
		return strings::join("\n\n", parts...)!;
	case let o: json::object =>
		match (json::as_str(json::get(o, "value"))) {
		case let s: str => return strings::dup(s)!;
		case => void;
		};
	case => void;
	};
	return strings::dup("")!;
};

// Events collected since the last call; the caller frees each one.
export fn take_events(c: *client) []event = {
	let ev = c.events;
	c.events = [];
	return ev;
};

@test fn uri_roundtrip() void = {
	let u = path_to_uri("/home/a b/ü.rs");
	defer free(u);
	assert(u == "file:///home/a%20b/%C3%BC.rs");
	let p = uri_to_path(u) as str;
	defer free(p);
	assert(p == "/home/a b/ü.rs");
};

@test fn columns_are_utf16() void = {
	let line = strings::toutf8("a😀b");
	assert(utf16_col(line, 5) == 3);
	assert(byte_col(line, 3) == 5);
	assert(byte_col(line, 99) == len(line));
};

@test fn framing_and_diagnostics() void = {
	let c = client { lang = strings::dup("x")!, name = strings::dup("t")!, root = strings::dup("")!, ... };
	defer finish(&c);
	let body = `{"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file:///tmp/a.py","diagnostics":[{"range":{"start":{"line":1,"character":2},"end":{"line":1,"character":5}},"severity":2,"message":"bad"}]}}`;
	let msg = fmt::asprintf("Content-Length: {}\r\n\r\n{}", len(body), body)!;
	defer free(msg);
	// split in the middle to prove partial reads work
	append(c.inbuf, strings::toutf8(msg)[..20]...)!;
	assert(!parse_one(&c));
	append(c.inbuf, strings::toutf8(msg)[20..]...)!;
	assert(parse_one(&c));
	let ev = take_events(&c);
	defer free(ev);
	assert(len(ev) == 1);
	let d = ev[0] as diagnostics;
	assert(d.path == "/tmp/a.py" && d.items[0].line == 1 && d.items[0].severity == 2);
	finish_event(ev[0]);
};

// Needs a real server on PATH, so it quietly passes without one.
@test fn talks_to_a_real_server() void = {
	let argv = match (find_server("python", "")) {
	case let a: []str => yield a;
	case => return;
	};
	defer { for (let s .. argv) free(s); free(argv); };
	let c = match (start(argv, "/tmp", "python")) {
	case let c: client => yield c;
	case => abort("start failed");
	};
	defer finish(&c);
	defer stop(&c);
	let src = strings::toutf8("import os\nx: int = \"no\"\nprint(x)\n");
	open(&c, "/tmp/lsp_probe.py", src);
	let got = false;
	let hov = false;
	for (let i = 0; i < 300 && !c.dead; i += 1) {
		poll(&c);
		if (c.ready && !hov) {
			hover_at(&c, "/tmp/lsp_probe.py", 2, 6, 7);
			hov = true;
		};
		let ev = take_events(&c);
		for (let e .. ev) {
			match (e) {
			case let d: diagnostics =>
				if (len(d.items) > 0) got = true;
			case let h: hover =>
				assert(h.token == 7);
			case => void;
			};
			finish_event(e);
		};
		free(ev);
		if (got) break;
		time::sleep(100 * time::MILLISECOND);
	};
	assert(got);
};

@test fn completes_and_jumps_with_a_real_server() void = {
	let argv = match (find_server("python", "")) {
	case let a: []str => yield a;
	case => return;
	};
	defer { for (let s .. argv) free(s); free(argv); };
	let c = match (start(argv, "/tmp", "python")) {
	case let c: client => yield c;
	case => abort("start failed");
	};
	defer finish(&c);
	defer stop(&c);
	open(&c, "/tmp/lsp_probe2.py", strings::toutf8("import os\nos.\nos.getcwd()\n"));
	let asked = false;
	let items = 0z;
	let jumped = false;
	for (let i = 0; i < 400 && !c.dead; i += 1) {
		poll(&c);
		if (c.ready && !asked) {
			completion_at(&c, "/tmp/lsp_probe2.py", 1, 3, 1);
			definition_at(&c, "/tmp/lsp_probe2.py", 2, 5, 2);
			asked = true;
		};
		let ev = take_events(&c);
		for (let e .. ev) {
			match (e) {
			case let cp: completion =>
				items = len(cp.items);
			case let l: location =>
				jumped = strings::hasprefix(l.path, "/") && l.token == 2;
			case => void;
			};
			finish_event(e);
		};
		free(ev);
		if (items > 0 && jumped) break;
		time::sleep(100 * time::MILLISECOND);
	};
	assert(items > 10);
	assert(jumped);
};

@test fn non_ascii_paths() void = {
	assert(language_id("/home/u/Загрузки/Leveret/main.rs") == "rust");
	assert(language_id("/home/u/Загрузки/Leveret/README") == "");
	assert(basename("/home/u/Загрузки/Leveret") == "Leveret");
};

@test fn lossy_text_is_valid() void = {
	const raw: [_]u8 = ['a', 0xe9, 'b', 0xe2, 0x82];
	const s = lossy(raw);
	defer free(s);
	assert(s == "a\uFFFDb\uFFFD\uFFFD");
	const ok = lossy(strings::toutf8("é😀"));
	defer free(ok);
	assert(ok == "é😀");
};
