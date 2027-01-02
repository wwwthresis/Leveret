// File-tree icons: real icons from Material Icon Theme (MIT), packed into assets/icons.bmp.

use paths;
use strings;

// Icon name for a file name (see icon_names in iconset.ha).
fn file_icon(name: str) str = {
	switch (name) {
	case "Makefile", "makefile", "GNUmakefile" =>
		return "makefile";
	case "Dockerfile" =>
		return "docker";
	case "LICENSE", "COPYING" =>
		return "license";
	case ".gitignore", ".gitattributes", ".gitmodules" =>
		return "git";
	case "README.md", "README" =>
		return "readme";
	case "build.sh", "install.sh" =>
		return "console";
	case =>
		void;
	};
	switch (paths::extension(name)) {
	case "ha" =>
		return "hare";
	case "rs" =>
		return "rust";
	case "py", "pyw" =>
		return "python";
	case "js", "mjs", "cjs" =>
		return "javascript";
	case "ts" =>
		return "typescript";
	case "jsx" =>
		return "react";
	case "tsx" =>
		return "react_ts";
	case "c" =>
		return "c";
	case "h" =>
		return "h";
	case "cpp", "cc", "cxx", "hpp", "hh" =>
		return "cpp";
	case "go" =>
		return "go";
	case "java" =>
		return "java";
	case "kt", "kts" =>
		return "kotlin";
	case "rb" =>
		return "ruby";
	case "php" =>
		return "php";
	case "lua" =>
		return "lua";
	case "zig" =>
		return "zig";
	case "sh", "bash", "zsh", "fish" =>
		return "console";
	case "md", "markdown" =>
		return "markdown";
	case "txt" =>
		return "document";
	case "json" =>
		return "json";
	case "toml" =>
		return "toml";
	case "yaml", "yml" =>
		return "yaml";
	case "xml" =>
		return "xml";
	case "html", "htm" =>
		return "html";
	case "css" =>
		return "css";
	case "scss", "sass" =>
		return "sass";
	case "sql" =>
		return "database";
	case "lock" =>
		return "lock";
	case "png", "jpg", "jpeg", "gif", "bmp", "webp" =>
		return "image";
	case "svg" =>
		return "svg";
	case "ttf", "otf", "woff", "woff2" =>
		return "font";
	case "tar", "gz", "zip", "xz", "zst", "bz2" =>
		return "zip";
	case "desktop", "conf", "cfg", "ini" =>
		return "settings";
	case =>
		return "file";
	};
};

// Icon name for a folder; well-known names get their own look.
fn folder_icon(name: str, open: bool) str = {
	let base = "folder";
	switch (name) {
	case "src", "source" =>
		base = "folder-src";
	case ".git" =>
		base = "folder-git";
	case ".github" =>
		base = "folder-github";
	case "docs", "doc" =>
		base = "folder-docs";
	case "test", "tests", "spec" =>
		base = "folder-test";
	case "images", "img", "icons", "pictures" =>
		base = "folder-images";
	case "config", "conf", ".config" =>
		base = "folder-config";
	case "scripts", "script" =>
		base = "folder-scripts";
	case "lib", "libs" =>
		base = "folder-lib";
	case "dist", "build", "out", "target" =>
		base = "folder-dist";
	case "assets", "resources", "static" =>
		base = "folder-resource";
	case "packaging", "packages" =>
		base = "folder-packages";
	case "core", "kernel" =>
		base = "folder-core";
	case "theme", "themes" =>
		base = "folder-theme";
	case "syntax", "grammar" =>
		base = "folder-syntax";
	case "tools", "tool", "bin" =>
		base = "folder-tools";
	case "tmp", "temp" =>
		base = "folder-temp";
	case "public" =>
		base = "folder-public";
	case =>
		void;
	};
	if (!open) {
		return base;
	};
	// "<base>-open" is in the atlas for every folder icon.
	const o = strings::concat(base, "-open")!;
	defer free(o);
	const idx = icon_index(o);
	if (idx < len(icon_names)) {
		return icon_names[idx];
	};
	return "folder-open";
};

// Position of a name in icon_names (len(icon_names) if it is missing).
fn icon_index(name: str) size = {
	for (let i = 0z; i < len(icon_names); i += 1) {
		if (icon_names[i] == name) {
			return i;
		};
	};
	return len(icon_names);
};

// Draws an icon from the atlas into a square of the given size.
fn draw_icon(u: *ui, ren: *opaque, name: str, x: f32, y: f32, size_px: f32) void = {
	const tex = match (u.icons) {
	case let t: *opaque =>
		yield t;
	case null =>
		return;
	};
	let i = icon_index(name);
	if (i >= len(icon_names)) {
		i = icon_index("file");
		if (i >= len(icon_names)) {
			return;
		};
	};
	const cell = ICON_CELL: f32;
	const src = frect {
		x = ((i % (ICON_COLS: size)): f32) * cell,
		y = ((i / (ICON_COLS: size)): f32) * cell,
		w = cell,
		h = cell,
	};
	const dst = frect { x = x, y = y, w = size_px, h = size_px };
	sdl_render_texture(ren, tex, &src, &dst);
};

// Icon of a tree entry; (x, cy) is the left edge and vertical center.
fn draw_entry_icon(u: *ui, ren: *opaque, name: str, is_dir: bool, open: bool, x: f32, cy: f32, s: f32) void = {
	const sz = 20.0f32 * s;
	if (is_dir) {
		draw_icon(u, ren, folder_icon(name, open), x, cy - sz / 2.0f32, sz);
	} else {
		draw_icon(u, ren, file_icon(name), x, cy - sz / 2.0f32, sz);
	};
};
