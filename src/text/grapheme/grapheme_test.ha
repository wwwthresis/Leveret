fn count(runes: []u32) size = {
	let s = state { ... };
	let n = 0z;
	for (let r .. runes) {
		if (!joins(&s, r)) {
			n += 1;
		};
	};
	return n;
};

@test fn marks_join_their_letter() void = {
	assert(count([0x65, 0x301, 0x78]) == 2);
	assert(count([0x2764, 0xfe0f]) == 1);
	// nothing to attach to after a newline or a tab
	assert(count([0x0a, 0x301]) == 2);
	assert(count([0x09, 0x301]) == 2);
};

@test fn emoji_sequences_are_one() void = {
	// thumbs up with a skin tone, and a family of three
	assert(count([0x1f44d, 0x1f3fd]) == 1);
	assert(count([0x1f468, 0x200d, 0x1f469, 0x200d, 0x1f467]) == 1);
	assert(count([0x61, 0x200d, 0x62]) == 2);
};

@test fn flags_come_in_pairs() void = {
	assert(count([0x1f1f7, 0x1f1fa]) == 1);
	assert(count([0x1f1f7, 0x1f1fa, 0x1f1ef, 0x1f1f5]) == 2);
	assert(count([0x1f1f7, 0x1f1fa, 0x1f1ef]) == 2);
};
