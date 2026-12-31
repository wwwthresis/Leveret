// git: repository state for the editor. Talks to the git binary, knows nothing about the GUI.

use fmt;
use fs;
use os;
use sort;
use strconv;
use strings;

// Blobs bigger than this are not diffed: the gutter would only get slow.
export def MAX_BLOB: size = 4 * 1024 * 1024;

// What a path looks like to git, ordered by how loudly it should be shown: a folder
// takes the strongest state found inside it.
export type state = enum u8 {
	CLEAN,
	IGNORED,
	UNTRACKED,
	STAGED,
	RENAMED,
	ADDED,
	MODIFIED,
	DELETED,
	CONFLICT,
};

export type change = struct {
	// relative to the top of the repository; directories end with '/'
	path: str,
	// where a renamed file came from, "" otherwise
	orig: str,
	// index and work tree columns of `git status`, '.' when untouched
	x: u8,
	y: u8,
	state: state,
};

export type repo = struct {
	top: str,
	gitdir: str,
	// current branch, or the short commit id when detached
	branch: str,
	detached: bool,
	upstream: str,
	ahead: size,
	behind: size,
	// files with a status, sorted by path
	changes: []change,
	// untracked and ignored directories, as git reports them (whole, not per file)
	dirs: []change,
	n_staged: size,
	n_changed: size,
	n_untracked: size,
	n_conflict: size,
	// mtimes of index and HEAD at the last refresh; a different value means a commit,
	// a checkout or staging happened outside the editor
	stamp: u64,
	// bumped whenever HEAD or the index moved, so cached bases know they are stale
	generation: u64,
};

fn dup(s: str) str = strings::dup(s)!;

// Folder holding the `.git` that git would use for dir, found without running git,
// so that trust can be asked for first. Caller frees.
export fn find_top(dir: str) (str | void) = {
	let at = match (os::realpath(dir)) {
	case let p: str => yield p;
	case fs::error => return;
	};
	// realpath hands out a static buffer
	const full = strings::dup(at)!;
	defer free(full);
	at = full;
	for (true) {
		const dot = fmt::asprintf("{}/.git", if (at == "/") "" else at)!;
		const found = os::exists(dot);
		free(dot);
		if (found) return strings::dup(at)!;
		if (at == "/") return;
		at = match (strings::rindex(at, '/')) {
		case let i: size =>
			yield if (i == 0) "/" else strings::fromutf8_unsafe(strings::toutf8(at)[..i]);
		case => return;
		};
	};
};

// Opens the repository that contains dir, or returns void when there is none (or no git).
export fn open(dir: str) (repo | void) = {
	const res = run(dir, ["rev-parse", "--show-toplevel", "--absolute-git-dir"], false);
	defer free(res.out);
	if (!res.ok) {
		return;
	};
	const ls = split_lines(res.out);
	defer free(ls);
	if (len(ls) < 2 || len(ls[0]) == 0) {
		return;
	};
	let r = repo {
		top = dup(ls[0]),
		gitdir = dup(ls[1]),
		branch = dup(""),
		detached = false,
		upstream = dup(""),
		ahead = 0,
		behind = 0,
		changes = [],
		dirs = [],
		n_staged = 0,
		n_changed = 0,
		n_untracked = 0,
		n_conflict = 0,
		stamp = 0,
		generation = 1,
	};
	r.stamp = stamp_of(&r);
	refresh(&r);
	return r;
};

fn drop_changes(cs: []change) void = {
	for (let c .. cs) {
		free(c.path);
		free(c.orig);
	};
	free(cs);
};

export fn finish(r: *repo) void = {
	drop_changes(r.changes);
	drop_changes(r.dirs);
	free(r.top);
	free(r.gitdir);
	free(r.branch);
	free(r.upstream);
};

fn mtime_of(path: str) u64 = match (os::stat(path)) {
case let st: fs::filestat =>
	yield (st.mtime.sec: u64) * 1000003u64 + (st.mtime.nsec: u64);
case => yield 0;
};

fn stamp_of(r: *repo) u64 = {
	let sum = 0u64;
	const names = ["index", "HEAD", "logs/HEAD"];
	for (let n .. names) {
		const p = fmt::asprintf("{}/{}", r.gitdir, n)!;
		defer free(p);
		sum = sum * 31u64 + mtime_of(p);
	};
	return sum;
};

// True when HEAD or the index changed since the last refresh. Cheap: three stat calls.
export fn moved(r: *repo) bool = stamp_of(r) != r.stamp;

fn classify(x: u8, y: u8) state = {
	if (x == 'D' || y == 'D') {
		return state::DELETED;
	};
	if (y == 'M' || y == 'T') {
		return state::MODIFIED;
	};
	if (x == 'R' || x == 'C') {
		return state::RENAMED;
	};
	if (x == 'A') {
		return state::ADDED;
	};
	if (x == 'M' || x == 'T') {
		return state::STAGED;
	};
	return state::CLEAN;
};

// The part of s after its first n spaces.
fn after_fields(s: str, n: size) str = {
	const b = strings::toutf8(s);
	let seen = 0z;
	for (let i = 0z; i < len(b); i += 1) {
		if (b[i] == ' ') {
			seen += 1;
			if (seen == n) {
				return strings::fromutf8_unsafe(b[i + 1..]);
			};
		};
	};
	return "";
};

fn cmp_change(a: const *opaque, b: const *opaque) int = {
	const x = a: *const change;
	const y = b: *const change;
	return strings::compare(x.path, y.path);
};

fn add(cs: []change, c: change) []change = {
	append(cs, c)!;
	return cs;
};

// Re-reads branch and file states. Takes a few milliseconds even in big repositories.
export fn refresh(r: *repo) void = {
	const res = run(r.top, ["status", "--porcelain=v2", "-z", "--branch", "--ignored=matching"], false);
	defer free(res.out);
	if (!res.ok) {
		return;
	};
	drop_changes(r.changes);
	drop_changes(r.dirs);
	r.changes = [];
	r.dirs = [];
	r.n_staged = 0;
	r.n_changed = 0;
	r.n_untracked = 0;
	r.n_conflict = 0;
	r.ahead = 0;
	r.behind = 0;
	free(r.upstream);
	r.upstream = dup("");
	r.detached = false;
	let oid = "";

	// entries are NUL-terminated; a rename is followed by one more entry with the old name
	let toks: []str = [];
	defer free(toks);
	let at = 0z;
	for (at < len(res.out)) {
		let end = at;
		for (end < len(res.out) && res.out[end] != 0) {
			end += 1;
		};
		append(toks, strings::fromutf8_unsafe(res.out[at..end]))!;
		at = end + 1;
	};

	for (let i = 0z; i < len(toks); i += 1) {
		const t = toks[i];
		if (len(t) < 2) {
			continue;
		};
		const b = strings::toutf8(t);
		if (strings::hasprefix(t, "# branch.oid ")) {
			oid = strings::trimprefix(t, "# branch.oid ");
		} else if (strings::hasprefix(t, "# branch.head ")) {
			const h = strings::trimprefix(t, "# branch.head ");
			if (h == "(detached)") {
				r.detached = true;
			} else {
				free(r.branch);
				r.branch = dup(h);
			};
		} else if (strings::hasprefix(t, "# branch.upstream ")) {
			free(r.upstream);
			r.upstream = dup(strings::trimprefix(t, "# branch.upstream "));
		} else if (strings::hasprefix(t, "# branch.ab ")) {
			const (a, bh) = strings::cut(strings::trimprefix(t, "# branch.ab "), " ");
			r.ahead = match (strconv::stoz(strings::trimprefix(a, "+"))) {
			case let n: size => yield n;
			case => yield 0;
			};
			r.behind = match (strconv::stoz(strings::trimprefix(bh, "-"))) {
			case let n: size => yield n;
			case => yield 0;
			};
		} else if (b[0] == '1' || b[0] == '2' || b[0] == 'u') {
			const x = b[2];
			const y = b[3];
			let path = "";
			let orig = "";
			let st = classify(x, y);
			if (b[0] == '1') {
				path = after_fields(t, 8);
			} else if (b[0] == '2') {
				path = after_fields(t, 9);
				if (i + 1 < len(toks)) {
					i += 1;
					orig = toks[i];
				};
			} else {
				path = after_fields(t, 10);
				st = state::CONFLICT;
				r.n_conflict += 1;
			};
			if (b[0] != 'u') {
				if (x != '.') {
					r.n_staged += 1;
				};
				if (y != '.') {
					r.n_changed += 1;
				};
			};
			r.changes = add(r.changes, change {
				path = dup(path), orig = dup(orig), x = x, y = y, state = st,
			});
		} else if (b[0] == '?' || b[0] == '!') {
			const path = strings::trimprefix(t, if (b[0] == '?') "? " else "! ");
			const st = if (b[0] == '?') state::UNTRACKED else state::IGNORED;
			if (b[0] == '?') {
				r.n_untracked += 1;
			};
			const c = change { path = dup(path), orig = dup(""), x = b[0], y = b[0], state = st };
			if (strings::hassuffix(path, "/")) {
				r.dirs = add(r.dirs, c);
			} else {
				r.changes = add(r.changes, c);
			};
		};
	};
	sort::sort(r.changes, size(change), &cmp_change)!;
	sort::sort(r.dirs, size(change), &cmp_change)!;

	if (r.detached) {
		free(r.branch);
		const short = if (len(oid) > 7) strings::fromutf8_unsafe(strings::toutf8(oid)[..7]) else oid;
		r.branch = dup(short);
	};
	const now = stamp_of(r);
	if (now != r.stamp) {
		r.stamp = now;
		r.generation += 1;
	};
};

// Path relative to the repository top, borrowed from abs; void when abs lies outside.
export fn rel(r: *repo, abs: str) (str | void) = {
	if (!strings::hasprefix(abs, r.top)) {
		return;
	};
	const rest = strings::fromutf8_unsafe(strings::toutf8(abs)[len(r.top)..]);
	if (rest == "") {
		return "";
	};
	if (!strings::hasprefix(rest, "/")) {
		return;
	};
	return strings::trimprefix(rest, "/");
};

// First index in r.changes whose path is not less than key.
fn lower_bound(r: *repo, key: str) size = {
	let lo = 0z;
	let hi = len(r.changes);
	for (lo < hi) {
		const mid = (lo + hi) / 2;
		if (strings::compare(r.changes[mid].path, key) < 0) {
			lo = mid + 1;
		} else {
			hi = mid;
		};
	};
	return lo;
};

// What to show for a path (relative to the top, as returned by rel()). A folder gets the
// strongest state of anything inside it, except ignored files.
export fn state_of(r: *repo, p: str, is_dir: bool) state = {
	for (let d .. r.dirs) {
		if (strings::hasprefix(p, d.path)) {
			return d.state;
		};
		if (is_dir && len(p) + 1 == len(d.path) && strings::hasprefix(d.path, p)) {
			return d.state;
		};
	};
	let best = state::CLEAN;
	const i = lower_bound(r, p);
	if (i < len(r.changes) && r.changes[i].path == p) {
		best = r.changes[i].state;
	};
	if (!is_dir) {
		return best;
	};
	const pre = if (len(p) == 0) dup("") else fmt::asprintf("{}/", p)!;
	defer free(pre);
	for (let j = lower_bound(r, pre); j < len(r.changes); j += 1) {
		const c = &r.changes[j];
		if (!strings::hasprefix(c.path, pre)) {
			break;
		};
		if (c.state != state::IGNORED && c.state: u8 > best: u8) {
			best = c.state;
		};
	};
	for (let d .. r.dirs) {
		if (d.state != state::IGNORED && strings::hasprefix(d.path, pre) && d.state: u8 > best: u8) {
			best = d.state;
		};
	};
	return best;
};

// The change entry of a file, if it has one.
export fn change_of(r: *repo, p: str) (*change | void) = {
	const i = lower_bound(r, p);
	if (i < len(r.changes) && r.changes[i].path == p) {
		return &r.changes[i];
	};
};

// ---- file contents ----

fn blob(r: *repo, spec: str) []u8 = {
	const res = run(r.top, ["show", spec], false);
	if (!res.ok || len(res.out) > MAX_BLOB) {
		free(res.out);
		return [];
	};
	return res.out;
};

// The committed text of a file (following a rename); empty when it is new.
export fn base_text(r: *repo, p: str) []u8 = {
	let from = p;
	match (change_of(r, p)) {
	case let c: *change =>
		if (len(c.orig) > 0) {
			from = c.orig;
		};
	case void => void;
	};
	const spec = fmt::asprintf("HEAD:{}", from)!;
	defer free(spec);
	return blob(r, spec);
};

// The staged text of a file; empty when it is not in the index.
export fn index_text(r: *repo, p: str) []u8 = {
	const spec = fmt::asprintf(":{}", p)!;
	defer free(spec);
	return blob(r, spec);
};

// ---- staging ----

export fn stage(r: *repo, p: str) bool = {
	const res = run(r.top, ["add", "--", p], false);
	free(res.out);
	return res.ok;
};

// `reset` also works in a repository without commits, unlike `restore --staged`.
export fn unstage(r: *repo, p: str) bool = {
	const res = run(r.top, ["reset", "-q", "--", p], false);
	free(res.out);
	return res.ok;
};

export fn stage_all(r: *repo) bool = {
	const res = run(r.top, ["add", "-A"], false);
	free(res.out);
	return res.ok;
};

export fn unstage_all(r: *repo) bool = {
	const res = run(r.top, ["reset", "-q"], false);
	free(res.out);
	return res.ok;
};

// Commits what is staged. On failure returns git's own message (the caller frees it).
// The message goes through a file so it can't be taken for an option or cut by quoting.
export fn commit_staged(r: *repo, msg: str) (void | str) = {
	const path = match (stash(strings::toutf8(msg))) {
	case let p: str => yield p;
	case void => return strings::dup("could not write the message to a temp file")!;
	};
	defer {
		match (os::remove(path)) {
		case => void;
		};
		free(path);
	};
	const res = run(r.top, ["commit", "-q", "--cleanup=strip", "-F", path], true);
	defer free(res.out);
	if (res.ok) {
		return;
	};
	const text = strings::trim(strings::fromutf8_unsafe(res.out));
	return strings::dup(if (len(text) > 0) text else "git commit failed")!;
};

fn ends_with_newline(t: []u8) bool = len(t) > 0 && t[len(t) - 1] == '\n';

fn put_line(patch: []u8, sign: u8, text: []u8) []u8 = {
	append(patch, sign)!;
	append(patch, text...)!;
	append(patch, '\n')!;
	return patch;
};

// Stages the blocks that overlap lines [from, from+count) of the new text, leaving the rest
// of the file's changes unstaged. `index` is the staged text, `new` the editor's text. On
// failure returns git's message.
export fn stage_hunk(
	r: *repo,
	p: str,
	index: []u8,
	new: []u8,
	from: size,
	count: size,
) (void | str) = {
	const a = lines(index);
	defer free(a);
	const b = lines(new);
	defer free(b);
	const hs = diff_lines(index, a, new, b);
	defer free(hs);

	let patch: []u8 = [];
	defer free(patch);
	const head = fmt::asprintf("--- a/{}\n+++ b/{}\n", p, p)!;
	defer free(head);
	append(patch, strings::toutf8(head)...)!;

	let delta = 0i64;
	let picked = 0z;
	for (let h .. hs) {
		let hit = false;
		if (h.new_len == 0 || count == 0) {
			hit = h.new_start <= from + count && h.new_start + h.new_len >= from;
		} else {
			hit = h.new_start < from + count && h.new_start + h.new_len > from;
		};
		if (!hit) {
			continue;
		};
		picked += 1;
		// zero-context hunks: a missing side points at the line before it
		const base = (h.old_start: i64) + delta;
		const os = if (h.old_len > 0) base + 1 else base;
		const ns = if (h.new_len > 0) base + 1 else base;
		const hdr = fmt::asprintf("@@ -{},{} +{},{} @@\n", os, h.old_len, ns, h.new_len)!;
		defer free(hdr);
		append(patch, strings::toutf8(hdr)...)!;
		for (let i = h.old_start; i < h.old_start + h.old_len; i += 1) {
			patch = put_line(patch, '-', index[a[i].start..a[i].end]);
		};
		if (h.old_len > 0 && h.old_start + h.old_len == len(a) && !ends_with_newline(index)) {
			append(patch, strings::toutf8("\\ No newline at end of file\n")...)!;
		};
		for (let i = h.new_start; i < h.new_start + h.new_len; i += 1) {
			patch = put_line(patch, '+', new[b[i].start..b[i].end]);
		};
		if (h.new_len > 0 && h.new_start + h.new_len == len(b) && !ends_with_newline(new)) {
			append(patch, strings::toutf8("\\ No newline at end of file\n")...)!;
		};
		delta += (h.new_len: i64) - (h.old_len: i64);
	};
	if (picked == 0) {
		return dup("Nothing to stage here");
	};

	const file = match (stash(patch)) {
	case let s: str => yield s;
	case void => return dup("Could not write a temporary file");
	};
	defer {
		os::remove(file): void;
		free(file);
	};
	const res = run(r.top, ["apply", "--cached", "--unidiff-zero", "--recount",
		"--ignore-whitespace", file], true);
	defer free(res.out);
	if (res.ok) {
		return;
	};
	const ls = split_lines(res.out);
	defer free(ls);
	return dup(if (len(ls) > 0) ls[0] else "git apply failed");
};

// ---- blame ----

export type commit = struct {
	sha: str,
	author: str,
	// seconds since the epoch
	time: i64,
	summary: str,
	// not committed yet: the line is only in the buffer or the work tree
	fresh: bool,
};

export type blame = struct {
	commits: []commit,
	// for every line of the text, an index into commits
	lines: []u32,
};

export fn blame_finish(b: *blame) void = {
	for (let c .. b.commits) {
		free(c.sha);
		free(c.author);
		free(c.summary);
	};
	free(b.commits);
	free(b.lines);
};

fn is_sha(s: str) bool = {
	if (len(s) != 40) {
		return false;
	};
	for (let c .. strings::toutf8(s)) {
		if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
			return false;
		};
	};
	return true;
};

fn num(s: str) i64 = match (strconv::stoi64(s)) {
case let n: i64 => yield n;
case => yield 0;
};

// Who last touched every line of text (a version of file p, usually the editor's unsaved one).
export fn blame_of(r: *repo, p: str, text: []u8) (blame | void) = {
	const file = match (stash(text)) {
	case let s: str => yield s;
	case void => return;
	};
	defer {
		os::remove(file): void;
		free(file);
	};
	const res = run(r.top, ["blame", "--porcelain", "--contents", file, "--", p], false);
	defer free(res.out);
	if (!res.ok) {
		return;
	};
	const tl = lines(text);
	const total = len(tl);
	free(tl);
	let b = blame {
		commits = [],
		// alloc([x...], 0) aborts in Hare
		lines = if (total == 0) [] else alloc([0u32...], total)!,
	};
	const ls = split_lines(res.out);
	defer free(ls);
	let cur = 0z;
	let final = 0z;
	for (let l .. ls) {
		if (len(l) == 0) {
			continue;
		};
		if (strings::toutf8(l)[0] == '\t') {
			if (final >= 1 && final <= total) {
				b.lines[final - 1] = cur: u32;
			};
			continue;
		};
		const f = strings::split(l, " ")!;
		defer free(f);
		if (len(f) >= 3 && is_sha(f[0])) {
			let found = false;
			for (let i = 0z; i < len(b.commits); i += 1) {
				if (b.commits[i].sha == f[0]) {
					cur = i;
					found = true;
					break;
				};
			};
			if (!found) {
				append(b.commits, commit {
					sha = dup(f[0]),
					author = dup(""),
					time = 0,
					summary = dup(""),
					fresh = strings::trim(f[0], '0') == "",
				})!;
				cur = len(b.commits) - 1;
			};
			final = match (strconv::stoz(f[2])) {
			case let n: size => yield n;
			case => yield 0;
			};
		} else if (len(b.commits) > 0) {
			const c = &b.commits[cur];
			if (strings::hasprefix(l, "author ")) {
				free(c.author);
				c.author = dup(strings::trimprefix(l, "author "));
			} else if (strings::hasprefix(l, "author-time ")) {
				c.time = num(strings::trimprefix(l, "author-time "));
			} else if (strings::hasprefix(l, "summary ")) {
				free(c.summary);
				c.summary = dup(strings::trimprefix(l, "summary "));
			};
		};
	};
	return b;
};

export type info = struct {
	sha: str,
	author: str,
	email: str,
	time: i64,
	message: str,
};

export fn info_finish(i: *info) void = {
	free(i.sha);
	free(i.author);
	free(i.email);
	free(i.message);
};

// Full details of a commit, for the popup over the blame text.
export fn commit_info(r: *repo, sha: str) (info | void) = {
	const res = run(r.top, ["show", "-s", "--format=%H%n%an%n%ae%n%at%n%B", sha], false);
	defer free(res.out);
	if (!res.ok) {
		return;
	};
	const ls = split_lines(res.out);
	defer free(ls);
	if (len(ls) < 4) {
		return;
	};
	let msg: []u8 = [];
	defer free(msg);
	for (let i = 4z; i < len(ls); i += 1) {
		append(msg, strings::toutf8(ls[i])...)!;
		append(msg, '\n')!;
	};
	const m = strings::trim(strings::fromutf8_unsafe(msg), '\n');
	return info {
		sha = dup(ls[0]),
		author = dup(ls[1]),
		email = dup(ls[2]),
		time = num(ls[3]),
		message = dup(m),
	};
};

fn plural(n: i64, unit: str) str = {
	if (n == 1) {
		return fmt::asprintf("1 {} ago", unit)!;
	};
	return fmt::asprintf("{} {}s ago", n, unit)!;
};

// "3 days ago" for the blame text. The caller frees the result.
export fn ago(now: i64, then: i64) str = {
	const s = now - then;
	if (s < 60) {
		return dup("just now");
	};
	if (s < 3600) {
		return plural(s / 60, "minute");
	};
	if (s < 86400) {
		return plural(s / 3600, "hour");
	};
	if (s < 2 * 86400) {
		return dup("yesterday");
	};
	if (s < 30 * 86400) {
		return plural(s / 86400, "day");
	};
	if (s < 365 * 86400) {
		return plural(s / (30 * 86400), "month");
	};
	return plural(s / (365 * 86400), "year");
};

// Author date of every commit of the last year, one YYYY-MM-DD per line.
export fn commit_dates(r: *repo) []u8 = {
	const res = run(r.top, ["log", "--since=54 weeks ago", "--date=short", "--format=%ad"], false);
	if (!res.ok) {
		free(res.out);
		return [];
	};
	return res.out;
};
