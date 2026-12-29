use strings;

fn doc_of(s: str) []block = parse(kind::MARKDOWN, strings::toutf8(s));

fn text(v: []span) str = {
	let out: []u8 = [];
	for (let s .. v) append(out, strings::toutf8(s.text)...)!;
	return strings::fromutf8_unsafe(out);
};

@test fn kinds() void = {
	assert(kind_of("a/README.MD") == kind::MARKDOWN);
	assert(kind_of("x.csv") == kind::CSV);
	assert(kind_of("v1.2/Makefile") == kind::NONE);
};

@test fn blocks() void = {
	const b = doc_of("# Title #\n\nfirst\nsecond\n\n- [x] done\n  - sub\n1. one\n\n> [!NOTE]\n> read\n\n```rust\nfn a() {}\n```\n---\n");
	defer finish(b);
	assert(len(b) == 8);
	assert(b[0].kind == bkind::HEADING && b[0].level == 1);
	const t = text(b[0].spans);
	defer free(t);
	assert(t == "Title");
	const p = text(b[1].spans);
	defer free(p);
	assert(p == "first second");
	assert(b[2].marker == "☑");
	assert(b[3].level == 1 && b[3].marker == "•");
	assert(b[4].marker == "1.");
	assert(b[5].kind == bkind::QUOTE);
	assert(b[6].kind == bkind::CODEBLOCK && b[6].lang == "rust" && b[6].text == "fn a() {}");
	assert(b[7].kind == bkind::RULE);
};

@test fn styles() void = {
	const v = inline(strings::toutf8("a **b** *c* `d*` [e](f) my_var_name 2 * 3"), 0);
	defer free_spans(v);
	const all = text(v);
	defer free(all);
	assert(all == "a b c d* e my_var_name 2 * 3");
	assert(v[1].style == BOLD && v[3].style == ITALIC);
	assert(v[5].style == CODE && v[7].style == LINK);
};

@test fn tables_and_html() void = {
	const b = doc_of("<div align=\"center\">\n<img src=\"logo.png\" width=\"96\">\n<img src=\"https://x/y.svg\" alt=\"ci\">\n</div>\n\n| a | b |\n|---|---|\n| 1 | 2 |\n");
	defer finish(b);
	assert(len(b) == 4);
	assert(b[0].kind == bkind::IMAGE && b[0].text == "logo.png" && b[0].width == 96 && b[0].centered);
	assert(b[1].kind == bkind::PARA);
	assert(b[2].head && len(b[2].cells) == 2 && !b[2].centered);
	assert(!b[3].head);
};

@test fn csv() void = {
	const b = parse(kind::CSV, strings::toutf8("name,note\r\nx,\"a, \"\"b\"\"\"\n"));
	defer finish(b);
	assert(len(b) == 2 && b[0].head);
	assert(b[1].cells[1][0].text == "a, \"b\"");
};

@test fn json_indent() void = {
	const b = parse(kind::JSON, strings::toutf8("{\"a\":[1.50,{}],\"b\":\"x,{y\"}"));
	defer finish(b);
	assert(b[0].text == "{\n  \"a\": [\n    1.50,\n    {}\n  ],\n  \"b\": \"x,{y\"\n}");
};

// cut-off and odd input must not crash
@test fn garbage() void = {
	const src = "<div\n|a|\n|-|\n```\n[![x](\n**\n> [!\n- \n\\\n<!--\n&\n# \n\"";
	const b = strings::toutf8(src);
	for (let i = 0z; i <= len(b); i += 1) {
		for (let k .. [kind::MARKDOWN, kind::CSV, kind::JSON]) {
			finish(parse(k, b[..i]));
			finish(parse(k, b[i..]));
		};
	};
};
