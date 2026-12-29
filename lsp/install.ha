// What can be installed, and the distribution command that does it. Nothing is downloaded or run
// here: versions, signatures and the sudo password stay with the package manager.

use io;
use os;
use os::exec;
use strings;

export type distro = enum {
	OTHER,
	ARCH,
	DEBIAN,
	FEDORA,
};

export type lang_entry = struct {
	name: str,
	id: str,
};

export const LANGUAGES: [_]lang_entry = [
	lang_entry { name = "Rust", id = "rust" },
	lang_entry { name = "Python", id = "python" },
	lang_entry { name = "Go", id = "go" },
	lang_entry { name = "C, C++", id = "c" },
	lang_entry { name = "JS, TS", id = "typescript" },
	lang_entry { name = "Lua", id = "lua" },
	lang_entry { name = "Zig", id = "zig" },
	lang_entry { name = "Shell", id = "shellscript" },
	lang_entry { name = "JSON", id = "json" },
];

export fn detect_distro() distro = {
	const file = match (os::open("/etc/os-release")) {
	case let f: io::file => yield f;
	case => return distro::OTHER;
	};
	defer io::close(file)!;
	const data = match (io::drain(file)) {
	case let d: []u8 => yield d;
	case => return distro::OTHER;
	};
	defer free(data);
	return match (strings::fromutf8(data)) {
	case let s: str => yield parse_os_release(s);
	case => yield distro::OTHER;
	};
};

// ID names the system itself, ID_LIKE the ones it is built on (CachyOS says "arch" there).
export fn parse_os_release(text: str) distro = {
	let found = distro::OTHER;
	let lines = strings::tokenize(text, "\n");
	for (let line => strings::next_token(&lines)) {
		if (!strings::hasprefix(line, "ID=") && !strings::hasprefix(line, "ID_LIKE=")) continue;
		const (_, val) = strings::cut(line, "=");
		let words = strings::tokenize(strings::trim(val, '"', '\''), " ");
		for (let w => strings::next_token(&words)) {
			const d = switch (w) {
			case "arch" => yield distro::ARCH;
			case "debian", "ubuntu" => yield distro::DEBIAN;
			case "fedora" => yield distro::FEDORA;
			case => yield distro::OTHER;
			};
			if (d != distro::OTHER && found == distro::OTHER) found = d;
		};
	};
	return found;
};

// "" when this distribution has no package we know of. Only names that were checked go here:
// a wrong one in a sudo line is worse than none.
export fn install_command(lang: str, d: distro) str = {
	switch (d) {
	case distro::ARCH =>
		return switch (lang) {
		case "rust" => yield "sudo pacman -S rust-analyzer";
		case "python" => yield "sudo pacman -S pyright";
		case "go" => yield "sudo pacman -S gopls";
		case "c", "cpp" => yield "sudo pacman -S clang";
		case "javascript", "typescript" => yield "sudo pacman -S typescript-language-server";
		case "lua" => yield "sudo pacman -S lua-language-server";
		case "zig" => yield "sudo pacman -S zls";
		case "shellscript" => yield "sudo pacman -S bash-language-server";
		case "json" => yield "sudo pacman -S vscode-json-languageserver";
		case => yield "";
		};
	case distro::DEBIAN =>
		return switch (lang) {
		case "python" => yield "sudo apt install python3-pylsp";
		case "go" => yield "sudo apt install gopls";
		case "c", "cpp" => yield "sudo apt install clangd";
		case => yield "";
		};
	case distro::FEDORA =>
		return switch (lang) {
		case "rust" => yield "sudo dnf install rust-analyzer";
		case "python" => yield "sudo dnf install python3-lsp-server";
		case "go" => yield "sudo dnf install golang-x-tools-gopls";
		case "c", "cpp" => yield "sudo dnf install clang-tools-extra";
		case => yield "";
		};
	case distro::OTHER =>
		return "";
	};
};

// Name of the server that would be used for the language, "" when there is none.
// override is the lsp.<language> line from the config; the result borrows from it.
export fn installed(lang: str, override: str) str = {
	if (len(override) > 0) {
		let words = strings::tokenize(override, " ");
		match (strings::next_token(&words)) {
		case let w: str => return if (runnable(w)) w else "";
		case done => return "";
		};
	};
	const all = candidates(lang);
	defer free_argv(all);
	for (let c .. all) {
		if (runnable(c[0])) return name_of(c[0]);
	};
	return "";
};

fn runnable(cmd: str) bool = {
	if (strings::contains(cmd, "/")) return os::exists(cmd);
	return exec::lookup(cmd) is str;
};

// candidates() is freed by the caller, so hand out a literal instead
fn name_of(cmd: str) str = {
	const names = ["rust-analyzer", "pyright-langserver", "basedpyright-langserver", "pylsp",
		"jedi-language-server", "gopls", "clangd", "ccls", "typescript-language-server",
		"vtsls", "lua-language-server", "zls", "bash-language-server",
		"vscode-json-language-server"];
	for (let n .. names) if (n == cmd) return n;
	return "";
};

@test fn os_release() void = {
	assert(parse_os_release("NAME=\"CachyOS Linux\"\nID=cachyos\nID_LIKE=arch\n") == distro::ARCH);
	assert(parse_os_release("ID=ubuntu\nID_LIKE=debian\n") == distro::DEBIAN);
	assert(parse_os_release("ID=\"linuxmint\"\nID_LIKE=\"ubuntu debian\"\n") == distro::DEBIAN);
	assert(parse_os_release("ID=fedora\nVERSION_ID=43\n") == distro::FEDORA);
	assert(parse_os_release("ID=void\n") == distro::OTHER);
};

@test fn commands() void = {
	for (let l .. LANGUAGES) {
		assert(install_command(l.id, distro::ARCH) != "");
		assert(install_command(l.id, distro::OTHER) == "");
		// a newline would run the line in the terminal
		assert(!strings::contains(install_command(l.id, distro::ARCH), "\n"));
	};
};

@test fn override_lookup() void = {
	assert(installed("rust", "/bin/sh -x") == "/bin/sh");
	assert(installed("rust", "no-such-server-here") == "");
};
