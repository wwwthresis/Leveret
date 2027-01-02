// fuzzy: loose matching for pick lists (quick open, theme chooser).

use sort;
use strings;

fn lower(c: u8) u8 = if (c >= 'A' && c <= 'Z') c + 32 else c;

fn boundary(c: u8) bool = c == '/' || c == '_' || c == '-' || c == '.' || c == ' ';

// Greedy subsequence match of pattern inside text[from..]. Returns the score, or -1.
fn run(pat: []u8, text: []u8, from: size) int = {
	let score = 0;
	let p = 0z;
	let last = 0z;
	let first = true;
	for (let i = from; i < len(text) && p < len(pat); i += 1) {
		if (lower(text[i]) != lower(pat[p])) {
			continue;
		};
		score += 1;
		if (!first && i == last + 1) {
			score += 8;
		};
		if (i == 0 || boundary(text[i - 1])) {
			score += 6;
		};
		first = false;
		last = i;
		p += 1;
	};
	if (p < len(pat)) {
		return -1;
	};
	return score;
};

// How well pattern matches text: -1 when its characters don't all appear in order, otherwise
// bigger is better. Case is ignored; a match inside the file name beats one in the folders.
export fn score(pattern: str, text: str) int = {
	const pat = strings::toutf8(pattern);
	const txt = strings::toutf8(text);
	if (len(pat) == 0) {
		return 0;
	};
	let s = run(pat, txt, 0);
	if (s < 0) {
		return -1;
	};
	let name = 0z;
	for (let i = 0z; i < len(txt); i += 1) {
		if (txt[i] == '/') {
			name = i + 1;
		};
	};
	if (name > 0) {
		const n = run(pat, txt, name);
		if (n >= 0) {
			s += 20 + n;
		};
	};
	// Shorter paths first among equals.
	return s * 4 - (len(txt) / 16): int;
};

type ranked = struct {
	at: size,
	score: int,
};

fn cmp(a: const *opaque, b: const *opaque) int = {
	const x = *(a: *ranked);
	const y = *(b: *ranked);
	if (x.score != y.score) {
		return if (x.score > y.score) -1 else 1;
	};
	return if (x.at < y.at) -1 else if (x.at > y.at) 1 else 0;
};

// Indices of the items that match, best first, at most limit of them. An empty pattern
// keeps the original order.
export fn rank(pattern: str, items: []str, limit: size) []size = {
	let out: []size = [];
	if (len(pattern) == 0) {
		for (let i = 0z; i < len(items) && i < limit; i += 1) {
			append(out, i)!;
		};
		return out;
	};
	let hits: []ranked = [];
	defer free(hits);
	for (let i = 0z; i < len(items); i += 1) {
		const s = score(pattern, items[i]);
		if (s >= 0) {
			append(hits, ranked { at = i, score = s })!;
		};
	};
	sort::sort(hits, size(ranked), &cmp)!;
	for (let i = 0z; i < len(hits) && i < limit; i += 1) {
		append(out, hits[i].at)!;
	};
	return out;
};

@test fn subsequence() void = {
	assert(score("abc", "a_b_c") >= 0);
	assert(score("abc", "acb") < 0);
	assert(score("", "anything") == 0);
	assert(score("ABC", "xabcx") >= 0);
	assert(score("z", "abc") < 0);
};

@test fn name_ranks_first() void = {
	const items: [_]str = [
		"src/graph/view/helper.ha",
		"graphview.ha",
		"docs/graph.md",
		"main.ha",
	];
	const r = rank("graph", items[..], 10);
	defer free(r);
	assert(len(r) == 3);
	// the file called graph.*, then the shorter prefix match, then the deep one
	assert(r[0] == 2 && r[1] == 1 && r[2] == 0);
	const all = rank("", items[..], 2);
	defer free(all);
	assert(len(all) == 2 && all[1] == 1);
};

@test fn consecutive_runs_win() void = {
	assert(score("lsp", "lspui.ha") > score("lsp", "l_s_p.ha"));
	assert(score("ui", "ui.ha") > score("ui", "build_unit.ha"));
};
