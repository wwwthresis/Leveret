use fmt;
use sort;
use strings;

// Linking after a re-index of one file must give the same links as linking from scratch.

let rng: u64 = 1;
fn rnd(n: size) size = {
	rng ^= rng << 13;
	rng ^= rng >> 7;
	rng ^= rng << 17;
	return (rng % (n: u64)): size;
};

const NFILES: size = 4;

fn gen(fi: size) []u8 = {
	let out: []u8 = [];
	const n = rnd(5);
	for (let i = 0z; i < n; i += 1) {
		const call = fmt::asprintf("fn f{}_{}() void = {{\n\tf{}_{}();\n\tf{}_{}();\n}};\n\n", fi, i,
			rnd(NFILES), rnd(5), rnd(NFILES), rnd(5))!;
		defer free(call);
		append(out, strings::toutf8(call)...)!;
	};
	return out;
};

fn dump(g: *graph) []str = {
	let out: []str = [];
	for (let i = 0z; i < len(g.edges); i += 1) {
		append(out, fmt::asprintf("{}->{}", g.nodes[g.edges[i].from].name, g.nodes[g.edges[i].to].name)!)!;
	};
	for (let i = 0z; i < len(g.flinks); i += 1) {
		append(out, fmt::asprintf("{}=>{} {}", g.files[g.flinks[i].from].path, g.files[g.flinks[i].to].path,
			g.flinks[i].w)!)!;
	};
	append(out, fmt::asprintf("links {}", g.links)!)!;
	sort::sort(out, size(str), &cmp_str)!;
	return out;
};

fn cmp_str(a: const *opaque, b: const *opaque) int = {
	const x = *(a: *str);
	const y = *(b: *str);
	return strings::compare(x, y);
};

fn free_all(l: []str) void = {
	for (let i = 0z; i < len(l); i += 1) free(l[i]);
	free(l);
};

@test fn relink_matches_full_link() void = {
	for (let seed = 0z; seed < 300; seed += 1) {
		rng = 1234567 + (seed: u64) * 104729;
		let inc = new();
		defer finish(&inc);
		let texts: [][]u8 = [];
		defer { for (let i = 0z; i < len(texts); i += 1) free(texts[i]); free(texts); };
		for (let f = 0z; f < NFILES; f += 1) {
			const t = gen(f);
			append(texts, t)!;
			const p = fmt::asprintf("f{}.ha", f)!;
			defer free(p);
			add_file(&inc, p, t);
		};
		link(&inc);
		place_new(&inc);
		refresh(&inc);
		for (let k = 0z; k < 4; k += 1) {
			const f = rnd(NFILES);
			free(texts[f]);
			texts[f] = gen(f);
			reindex_file(&inc, f, texts[f]);
			refresh(&inc);
		};
		let fresh = new();
		defer finish(&fresh);
		for (let f = 0z; f < NFILES; f += 1) {
			const p = fmt::asprintf("f{}.ha", f)!;
			defer free(p);
			add_file(&fresh, p, texts[f]);
		};
		link(&fresh);
		place_new(&fresh);
		refresh(&fresh);
		const a = dump(&inc);
		const b = dump(&fresh);
		defer free_all(a);
		defer free_all(b);
		if (len(a) != len(b)) {
			fmt::errorln("seed", seed, len(a), len(b))!;
			for (let i = 0z; i < len(a); i += 1) fmt::errorln("inc  ", a[i])!;
			for (let i = 0z; i < len(b); i += 1) fmt::errorln("fresh", b[i])!;
			abort("relink");
		};
		for (let i = 0z; i < len(a); i += 1) {
			if (a[i] != b[i]) {
				fmt::errorln("seed", seed, a[i], b[i])!;
				abort("relink");
			};
		};
		for (let i = 0z; i < len(inc.nodes); i += 1) {
			assert(len(links_of(&inc, i)) == inc.nodes[i].deg);
		};
	};
};
