// Asking whether a folder may run things: git and language servers both go by its configs.

use fmt;
use fs;
use git;
use os;
use paths;
use session;
use strings;
use trust;

type trustui = struct {
	// what the dialog asks about, and the title it borrows
	folder: str,
	ask: str,
	// the last folder a card was shown for
	told: str,
	// answer for the current file, kept so the disk is not walked every frame
	path: str,
	root: str,
	seen: size,
	blocked: str,
	// set when the answer changed, so a card is considered once
	fresh: bool,
};

fn trustui_new() trustui = trustui {
	folder = "",
	ask = "",
	told = "",
	path = "",
	root = "",
	seen = 0,
	blocked = "",
	fresh = false,
};

fn trustui_finish(t: *trustui) void = {
	drop(t.folder);
	drop(t.ask);
	drop(t.told);
	drop(t.path);
	drop(t.root);
	drop(t.blocked);
};

// The folder trust is given to: the repository if there is one, else the folder itself.
// Caller frees.
fn trust_folder_of(dir: str) str = {
	match (git::find_top(dir)) {
	case let top: str => return top;
	case void => void;
	};
	match (os::realpath(dir)) {
	case let p: str => return strings::dup(p)!;
	case fs::error => return strings::dup(dir)!;
	};
};

// Adds dir's folder to blocked unless it is trusted already.
fn untrusted_folder(a: *app, dir: str) (str | void) = {
	// builds remember the path as it was opened
	if (trust::has(a.trusted, dir)) {
		return;
	};
	const f = trust_folder_of(dir);
	if (trust::has(a.trusted, f)) {
		free(f);
		return;
	};
	return f;
};

// The folder that has to be trusted before a language server may look at path, or "".
// A file outside the project needs its own folder trusted as well.
fn lsp_blocked(a: *app, path: str) str = {
	const t = &a.tr;
	if (path == t.path && a.root == t.root && len(a.trusted) == t.seen) {
		return t.blocked;
	};
	drop(t.path);
	drop(t.root);
	drop(t.blocked);
	t.path = strings::dup(path)!;
	t.root = strings::dup(a.root)!;
	t.seen = len(a.trusted);
	t.blocked = "";
	t.fresh = true;

	if (len(a.root) > 0) {
		match (untrusted_folder(a, a.root)) {
		case let f: str =>
			t.blocked = f;
			return t.blocked;
		case void => void;
		};
		if (strings::hasprefix(path, a.root) && len(path) > len(a.root)
				&& strings::toutf8(path)[len(a.root)] == '/') {
			return t.blocked;
		};
	};
	match (untrusted_folder(a, paths::dirname(path))) {
	case let f: str => t.blocked = f;
	case void => void;
	};
	return t.blocked;
};

// One card per folder, whichever of the two noticed first.
fn trust_warn(a: *app, folder: str) void = {
	const t = &a.tr;
	if (folder == t.told) {
		return;
	};
	drop(t.told);
	t.told = strings::dup(folder)!;
	notice(a, 1, "trust", "Folder not trusted",
		"Git and language servers are off here. Click to decide.", action::TRUST_FOLDER, true);
};

// From the card, the Git tab or the menu.
fn trust_ask(a: *app) void = {
	const t = &a.tr;
	let folder = "";
	if (len(a.g.locked) > 0) {
		folder = strings::dup(a.g.locked)!;
	} else if (len(cur(a).path) > 0 && len(lsp_blocked(a, cur(a).path)) > 0) {
		folder = strings::dup(t.blocked)!;
	} else {
		const here = if (len(a.root) > 0) a.root
			else if (len(cur(a).path) > 0) paths::dirname(cur(a).path)
			else "";
		if (len(here) == 0) {
			say(a, "No folder to trust yet");
			return;
		};
		match (untrusted_folder(a, here)) {
		case let f: str => folder = f;
		case void =>
			say(a, "This folder is already trusted");
			return;
		};
	};
	drop(t.folder);
	t.folder = folder;
	drop(t.ask);
	t.ask = fmt::asprintf("Trust {}?", paths::basename(t.folder))!;
	// the dialog owns the list and frees it
	let items: []str = [];
	append(items, strings::dup("Trust this folder")!)!;
	append(items, strings::dup("Not now")!)!;
	ui_open_list(&a.u, action::TRUST_FOLDER, t.ask,
		"Its configs can run any program.", items);
};

fn trust_pick(a: *app, at: size) void = {
	ui_close_prompt(&a.u);
	if (at != 0 || len(a.tr.folder) == 0) {
		return;
	};
	const next = trust::add(a.trusted, a.tr.folder);
	free(a.trusted);
	a.trusted = next;
	session::trusted_save(a.trusted);
};
