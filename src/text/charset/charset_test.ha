use bytes;
use strings;

fn check(data: []u8, want: kind, text: str) void = {
	assert(detect(data) == want);
	const got = decode(data, want);
	defer free(got);
	assert(bytes::equal(got, strings::toutf8(text)));
	const back = encode(got, want) as []u8;
	defer free(back);
	assert(bytes::equal(back, data));
};

@test fn round_trips() void = {
	check(strings::toutf8("plain text"), kind::UTF8, "plain text");
	check([0xef, 0xbb, 0xbf, 'h', 'i'], kind::UTF8_BOM, "hi");
	check([0xff, 0xfe, 'h', 0, 0x3f, 0x04, 0x3d, 0xd8, 0x00, 0xde], kind::UTF16LE, "hп😀");
	check([0xfe, 0xff, 0, 'h', 0x04, 0x3f], kind::UTF16BE, "hп");
	// "// привет" and "café naïve"
	check(['/', '/', ' ', 0xef, 0xf0, 0xe8, 0xe2, 0xe5, 0xf2], kind::CP1251, "// привет");
	check(['c', 'a', 'f', 0xe9, ' ', 'n', 'a', 0xef, 'v', 'e'], kind::CP1252, "café naïve");
};

@test fn every_byte_survives() void = {
	let all: []u8 = [];
	defer free(all);
	for (let c = 1u; c < 256; c += 1) {
		append(all, c: u8)!;
	};
	assert(lossless(all, kind::CP1251));
	assert(lossless(all, kind::CP1252));
};

@test fn damaged_and_binary_stay_as_they_are() void = {
	// mostly good UTF-8 with one stray byte
	assert(detect([0xd0, 0xbf, 0xd1, 0x80, ' ', 0xff]) == kind::UTF8);
	assert(detect([0, 0xff, 0xff]) == kind::UTF8);
	// odd length UTF-16 would lose its last byte
	assert(detect([0xff, 0xfe, 'a']) == kind::UTF8);
};

@test fn says_what_does_not_fit() void = {
	const r = encode(strings::toutf8("ok é"), kind::CP1251) as unmappable;
	assert(r: rune == 'é');
};
