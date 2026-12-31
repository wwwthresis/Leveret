@test fn typing_turns_into_flow() void = {
	let p = new();
	key(&p, 1000);
	assert(mood_at(&p, 1100, 100, 14, 3) == mood::TYPING);
	for (let t = 2000u64; t <= 22000; t += 1000) key(&p, t);
	assert(mood_at(&p, 22100, 100, 14, 3) == mood::FLOW);
	// a pause starts the count over
	key(&p, 30000);
	assert(mood_at(&p, 30100, 100, 14, 3) == mood::TYPING);
};

@test fn reactions_wear_off() void = {
	let p = new();
	build_started(&p);
	assert(mood_at(&p, 10, 0, 14, 3) == mood::BUILDING);
	build_done(&p, false, 100);
	assert(mood_at(&p, 200, 0, 14, 3) == mood::FAILED);
	saved(&p, 300);
	assert(mood_at(&p, 400, 0, 14, 3) == mood::FAILED);
	assert(mood_at(&p, 9000, 0, 14, 3) == mood::IDLE);
};

@test fn time_and_season() void = {
	let p = new();
	assert(mood_at(&p, 5000, 200000, 14, 3) == mood::ASLEEP);
	assert(mood_at(&p, 5000, 0, 14, 12) == mood::SNOW);
	assert(mood_at(&p, 20500, 0, 2, 3) == mood::YAWN);
	assert(mood_at(&p, 25000, 0, 2, 3) == mood::IDLE);
};

@test fn sleeping_needs_no_wakeups() void = {
	let p = new();
	assert(next_change(&p, 1000, 130000, 14) == 0);
	assert(next_change(&p, 1000, 0, 14) == 2850);
};

@test fn only_open_eyes_follow() void = {
	match (pupils(face(mood::IDLE, false))) {
	case let p: ((size, size), (size, size)) => assert((p.0).1 <= (p.1).0);
	case void => abort();
	};
	assert(pupils(face(mood::IDLE, true)) is void);
	assert(pupils(face(mood::ASLEEP, false)) is void);
	assert(gaze(50.0, 100.0) == 0.5);
	assert(gaze(-900.0, 100.0) == -1.0);
};
