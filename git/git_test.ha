use os::exec;
use bytes;
use fs;
use io;
use os;
use strings;

def DIR: str = "/tmp/leveret-git-test";

fn put(path: str, text: str) void = {
	const f = os::create(path, 0o644, fs::flag::WRONLY | fs::flag::TRUNC)!;
	io::writeall(f, strings::toutf8(text))!;
	io::close(f)!;
};

fn sh(args: []str) void = {
	const res = run(DIR, args, true);
	defer free(res.out);
	assert(res.ok, strings::fromutf8_unsafe(res.out));
};

// A repository with one commit: a.txt, sub/b.txt.
fn fixture() void = {
	match (os::rmdirall(DIR)) {
	case => void;
	};
	os::mkdirs(DIR, 0o755)!;
	os::mkdirs("/tmp/leveret-git-test/sub", 0o755)!;
	sh(["init", "-q", "-b", "main"]);
	sh(["config", "user.name", "Test Person"]);
	sh(["config", "user.email", "t@example.com"]);
	sh(["config", "commit.gpgsign", "false"]);
	put("/tmp/leveret-git-test/a.txt", "one\ntwo\nthree\nfour\nfive\nsix\n");
	put("/tmp/leveret-git-test/sub/b.txt", "b\n");
	sh(["add", "."]);
	sh(["commit", "-q", "-m", "first"]);
};

@test fn reports_states() void = {
	fixture();
	put("/tmp/leveret-git-test/a.txt", "one\nTWO\nthree\nfour\nfive\nsix\n");
	put("/tmp/leveret-git-test/c.txt", "new\n");
	put("/tmp/leveret-git-test/.gitignore", "build/\n");
	os::mkdirs("/tmp/leveret-git-test/build", 0o755)!;
	put("/tmp/leveret-git-test/build/x.o", "junk");
	put("/tmp/leveret-git-test/sub/b.txt", "b2\n");

	let r = open(DIR) as repo;
	defer finish(&r);
	assert(r.branch == "main");
	assert(state_of(&r, "a.txt", false) == state::MODIFIED);
	assert(state_of(&r, "c.txt", false) == state::UNTRACKED);
	assert(state_of(&r, "build/x.o", false) == state::IGNORED);
	assert(state_of(&r, "build", true) == state::IGNORED);
	// a folder shows what is inside it
	assert(state_of(&r, "sub", true) == state::MODIFIED);
	assert(state_of(&r, "", true) == state::MODIFIED);
	assert(r.n_untracked >= 2);
	assert(rel(&r, "/tmp/leveret-git-test/sub/b.txt") as str == "sub/b.txt");
	assert(rel(&r, "/elsewhere/x") is void);

	const base = base_text(&r, "a.txt");
	defer free(base);
	assert(bytes::equal(base, strings::toutf8("one\ntwo\nthree\nfour\nfive\nsix\n")));
	assert(!moved(&r));
	sh(["add", "c.txt"]);
	assert(moved(&r));
	refresh(&r);
	assert(state_of(&r, "c.txt", false) == state::ADDED);
	assert(!moved(&r));
};

@test fn stages_one_hunk() void = {
	fixture();
	const edited = "one\nTWO\nthree\nfour\nFIVE\nsix\n";
	put("/tmp/leveret-git-test/a.txt", edited);
	let r = open(DIR) as repo;
	defer finish(&r);

	const idx = index_text(&r, "a.txt");
	defer free(idx);
	// the second change only: line 4 (0-based), one line
	match (stage_hunk(&r, "a.txt", idx, strings::toutf8(edited), 4, 1)) {
	case void => void;
	case let e: str =>
		abort(e);
	};
	const now = index_text(&r, "a.txt");
	defer free(now);
	assert(bytes::equal(now, strings::toutf8("one\ntwo\nthree\nfour\nFIVE\nsix\n")));

	// and the first, a deletion further down is handled too
	const idx2 = index_text(&r, "a.txt");
	defer free(idx2);
	match (stage_hunk(&r, "a.txt", idx2, strings::toutf8(edited), 1, 1)) {
	case void => void;
	case let e: str =>
		abort(e);
	};
	const all = index_text(&r, "a.txt");
	defer free(all);
	assert(bytes::equal(all, strings::toutf8(edited)));
};

@test fn stages_insertions_and_deletions() void = {
	fixture();
	const edited = "one\nthree\nfour\nfive\nnew\nsix\n";
	put("/tmp/leveret-git-test/a.txt", edited);
	let r = open(DIR) as repo;
	defer finish(&r);
	const idx = index_text(&r, "a.txt");
	defer free(idx);
	// "two" was removed: a marker at line 1 without lines of its own
	match (stage_hunk(&r, "a.txt", idx, strings::toutf8(edited), 1, 0)) {
	case void => void;
	case let e: str =>
		abort(e);
	};
	const mid = index_text(&r, "a.txt");
	defer free(mid);
	assert(bytes::equal(mid, strings::toutf8("one\nthree\nfour\nfive\nsix\n")));
	match (stage_hunk(&r, "a.txt", mid, strings::toutf8(edited), 4, 1)) {
	case void => void;
	case let e: str =>
		abort(e);
	};
	const end = index_text(&r, "a.txt");
	defer free(end);
	assert(bytes::equal(end, strings::toutf8(edited)));
};

@test fn blames_buffer_text() void = {
	fixture();
	const edited = "one\nTWO\nthree\nfour\nfive\nsix\n";
	let r = open(DIR) as repo;
	defer finish(&r);
	let b = blame_of(&r, "a.txt", strings::toutf8(edited)) as blame;
	defer blame_finish(&b);
	assert(len(b.lines) == 6);
	const first = b.commits[b.lines[0]];
	assert(first.author == "Test Person");
	assert(first.summary == "first");
	assert(!first.fresh);
	// the edited line is only in the buffer
	assert(b.commits[b.lines[1]].fresh);
	assert(!b.commits[b.lines[2]].fresh);
	const info = commit_info(&r, first.sha) as info;
	defer info_finish(&info);
	assert(info.message == "first");
	assert(info.email == "t@example.com");
};

@test fn says_how_long_ago() void = {
	const cases: [_](i64, str) = [
		(5, "just now"), (120, "2 minutes ago"), (3600, "1 hour ago"),
		(86400 + 5, "yesterday"), (5 * 86400, "5 days ago"),
		(70 * 86400, "2 months ago"), (800 * 86400, "2 years ago"),
	];
	for (let c .. cases) {
		const s = ago(1000000, 1000000 - c.0);
		defer free(s);
		assert(s == c.1);
	};
};

@test fn no_repo_is_void() void = {
	os::mkdirs("/tmp/leveret-git-none", 0o755)!;
	assert(open("/tmp/leveret-git-none") is void);
};

@test fn blames_nothing() void = {
	fixture();
	let b = blame_of(&(open(DIR) as repo), "a.txt", []) as blame;
	defer blame_finish(&b);
	assert(len(b.lines) == 0);
};

@test fn commits_what_is_staged() void = {
	fixture();
	put("/tmp/leveret-git-test/a.txt", "changed\n");
	put("/tmp/leveret-git-test/new.txt", "x\n");
	let r = open(DIR) as repo;
	defer finish(&r);

	// nothing staged yet: git refuses and says why
	match (commit_staged(&r, "nope")) {
	case let e: str =>
		assert(len(e) > 0);
		free(e);
	case void => abort("commit with nothing staged");
	};

	assert(stage_all(&r));
	refresh(&r);
	assert(r.n_staged == 2);
	assert(unstage_all(&r));
	assert(stage(&r, "a.txt"));
	refresh(&r);
	assert(r.n_staged == 1);

	// quotes, a dash first and a second line must survive as they are
	match (commit_staged(&r, "-m \"quoted\"\n\nbody line")) {
	case void => void;
	case let e: str => abort(e);
	};
	const res = run(DIR, ["log", "-1", "--format=%B"], false);
	defer free(res.out);
	assert(strings::hasprefix(strings::fromutf8_unsafe(res.out), "-m \"quoted\"\n\nbody line"));
	refresh(&r);
	assert(r.n_staged == 0);
};

@test fn signs_with_a_typed_passphrase() void = {
	fixture();
	const key = "/tmp/leveret-git-test-key";
	match (os::remove(key)) {
	case => void;
	};
	const gen = exec::cmd("ssh-keygen", "-q", "-t", "ed25519", "-N", "s3cret", "-f", key);
	match (gen) {
	case let c: exec::command =>
		const p = exec::start(&c)!;
		exec::check(&exec::wait(&p)!)!;
	case => return; // no ssh-keygen here, nothing to test
	};
	sh(["config", "gpg.format", "ssh"]);
	sh(["config", "gpg.ssh.program", "ssh-keygen"]);
	sh(["config", "user.signingkey", key]);
	sh(["config", "commit.gpgsign", "true"]);
	put("/tmp/leveret-git-test/a.txt", "signed\n");
	let r = open(DIR) as repo;
	defer finish(&r);
	assert(stage(&r, "a.txt"));

	// locked key and nobody to ask: git says so
	match (commit_staged(&r, "locked")) {
	case let e: str =>
		assert(strings::contains(e, "passphrase") || strings::contains(e, "askpass") || strings::contains(e, "Load key"), e);
		free(e);
	case void => abort("signed without the passphrase");
	};

	assert(set_passphrase("s3cret"));
	match (commit_staged(&r, "unlocked")) {
	case void => void;
	case let e: str => abort(e);
	};
	forget_passphrase();
	assert(len(helper) == 0 && len(secret) == 0);
};

@test fn top_is_found_without_git() void = {
	const base = "/tmp/leveret-find-top-test";
	const sub = "/tmp/leveret-find-top-test/repo/a/b";
	os::mkdirs(sub, 0o700)!;
	os::mkdirs("/tmp/leveret-find-top-test/repo/.git", 0o700)!;
	defer os::rmdirall(base)!;
	const top = find_top(sub) as str;
	defer free(top);
	assert(strings::hassuffix(top, "/leveret-find-top-test/repo"));
	assert(find_top("/tmp/leveret-find-top-test/missing") is void);
};
