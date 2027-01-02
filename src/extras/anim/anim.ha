// anim: animation math.

// ---- basic functions ----

export fn absf(x: f32) f32 = {
	if (x < 0.0) {
		return -x;
	};
	return x;
};

export fn clamp01(x: f32) f32 = {
	if (x < 0.0) {
		return 0.0;
	};
	if (x > 1.0) {
		return 1.0;
	};
	return x;
};

export fn smooth(t: f32) f32 = {
	const c = clamp01(t);
	return c * c * (3.0f32 - 2.0f32 * c);
};

export fn ease_out(t: f32) f32 = {
	const c = 1.0f32 - clamp01(t);
	return 1.0f32 - c * c * c;
};

// ---- approaching a target ----

// The fraction of the remaining distance a value covers in time dt at speed rate (1/s).
export fn decay_factor(rate: f32, dt: f32) f32 = {
	const x = rate * dt;
	if (x <= 0.0) {
		return 0.0;
	};
	const denom = 1.0f32 + x + x * x / 2.0f32 + x * x * x / 6.0f32;
	return 1.0f32 - 1.0f32 / denom;
};

// One step of exponential approach cur → target.
export fn approach(cur: f32, target: f32, rate: f32, dt: f32, eps: f32) f32 = {
	const next = cur + (target - cur) * decay_factor(rate, dt);
	if (absf(target - next) < eps) {
		return target;
	};
	return next;
};

// One step of a critically damped spring: it starts gently, never overshoots, and the speed
// carries over when the target moves again (a wheel spun in a row feels like one motion).
export fn spring(cur: f32, vel: *f32, target: f32, omega: f32, dt: f32, eps: f32) f32 = {
	const x = omega * dt;
	// e^-x without libm, same rational form as decay_factor
	const e = 1.0f32 / (1.0f32 + x + x * x / 2.0f32 + x * x * x / 6.0f32);
	const d = cur - target;
	const t = (*vel + omega * d) * dt;
	const next = target + (d + t) * e;
	*vel = (*vel - omega * t) * e;
	if (absf(target - next) < eps && absf(*vel) < eps * 8.0f32) {
		*vel = 0.0f32;
		return target;
	};
	return next;
};

// ---- cursor blink ----
// 1000 ms cycle: 450 lit, 150 fading out, 250 off, 150 fading back in.

def BLINK_CYCLE: u64 = 1000;
def BLINK_ON: u64 = 450;
def BLINK_FADE: u64 = 150;
def BLINK_OFF: u64 = 250;
// a fade is short and dim, 30 frames a second are plenty
def BLINK_STEP: u32 = 33;
// nobody is typing for this long: the cursor stays lit and the window can rest
export def REST_AFTER: u64 = 30000;

export type blink = struct {
	// Cursor opacity 0..1.
	alpha: f32,
	// How many milliseconds until it changes.
	wait_ms: u32,
};

// Blink state idle_ms milliseconds after the last input.
export fn blink_at(idle_ms: u64) blink = {
	if (idle_ms >= REST_AFTER) {
		return blink { alpha = 1.0, wait_ms = 1000 };
	};
	const p = idle_ms % BLINK_CYCLE;
	const fade_out_end = BLINK_ON + BLINK_FADE;
	const off_end = fade_out_end + BLINK_OFF;
	if (p < BLINK_ON) {
		return blink { alpha = 1.0, wait_ms = (BLINK_ON - p): u32 };
	};
	if (p < fade_out_end) {
		const t = ((p - BLINK_ON): f32) / (BLINK_FADE: f32);
		return blink { alpha = 1.0f32 - smooth(t), wait_ms = BLINK_STEP };
	};
	if (p < off_end) {
		return blink { alpha = 0.0, wait_ms = (off_end - p): u32 };
	};
	const t = ((p - off_end): f32) / (BLINK_FADE: f32);
	return blink { alpha = smooth(t), wait_ms = BLINK_STEP };
};

// ---- cursor trail ----
// The cursor is a quadrilateral whose four corners chase the target at different speeds.

// Speeds are in 1/s: in 1/rate seconds a corner covers ~63% of the remaining distance.
export def TRAIL_FAST: f32 = 45.0;
export def TRAIL_SLOW: f32 = 11.0;

// Corner speed.
export fn corner_rate(cu: f32, cv: f32, dx: f32, dy: f32) f32 = {
	const m = if (absf(dx) > absf(dy)) absf(dx) else absf(dy);
	if (m < 0.5) {
		return TRAIL_FAST;
	};
	const nx = dx / m;
	const ny = dy / m;
	// The dot product with the direction lies in [−1, 1].
	const dot = (cu - 0.5f32) * nx + (cv - 0.5f32) * ny;
	const t = clamp01((dot + 1.0f32) / 2.0f32);
	return TRAIL_SLOW + (TRAIL_FAST - TRAIL_SLOW) * t;
};

export fn trail_alpha(dist: f32, unit: f32) f32 = {
	if (unit <= 0.0) {
		return 1.0;
	};
	return 1.0f32 - 0.75f32 * smooth(dist / unit);
};

// ---- scroll blur ----

// How many copies of the line to draw along the path per frame. dy is the scroll offset per frame
// in pixels. 1 means no blur.
export fn blur_samples(dy: f32) int = {
	const a = absf(dy);
	if (a < 2.0) {
		return 1;
	};
	let k = (a / 2.0f32): int;
	if (k < 2) {
		k = 2;
	};
	if (k > 8) {
		k = 8;
	};
	return k;
};

// ---- tests: hare test anim ----

@test fn decay_is_bounded_and_monotonic() void = {
	let prev = 0.0f32;
	for (let i = 1; i <= 200; i += 1) {
		const f = decay_factor(30.0, (i: f32) * 0.001f32);
		assert(f >= prev);
		assert(f < 1.0);
		prev = f;
	};
	assert(decay_factor(30.0, 0.0) == 0.0);
	assert(decay_factor(0.0, 1.0) == 0.0);
	// Close to a true exponential: 1 − e^−1 ≈ 0.632
	const one = decay_factor(1.0, 1.0);
	assert(one > 0.62 && one < 0.64);
};

@test fn approach_converges_without_overshoot() void = {
	let x = 0.0f32;
	for (let i = 0; i < 600; i += 1) {
		x = approach(x, 100.0, 18.0, 0.016, 0.05);
		assert(x <= 100.0);
	};
	assert(x == 100.0);
	// A long frame does not overshoot the target.
	assert(approach(0.0, 10.0, 60.0, 5.0, 0.0) < 10.0001);
	// Works downward too.
	assert(approach(10.0, 0.0, 18.0, 0.016, 0.05) < 10.0);
};

@test fn frame_rate_independence() void = {
	// One 1/30 s step ≈ two 1/60 s steps (tolerance for the exp approximation).
	const a = approach(0.0, 100.0, 20.0, 1.0f32 / 30.0f32, 0.0);
	let b = approach(0.0, 100.0, 20.0, 1.0f32 / 60.0f32, 0.0);
	b = approach(b, 100.0, 20.0, 1.0f32 / 60.0f32, 0.0);
	assert(absf(a - b) < 3.0);
};

@test fn easing_ranges() void = {
	assert(smooth(-1.0) == 0.0);
	assert(smooth(2.0) == 1.0);
	assert(smooth(0.5) > 0.49 && smooth(0.5) < 0.51);
	assert(ease_out(0.0) == 0.0);
	assert(ease_out(1.0) == 1.0);
	assert(ease_out(0.3) > 0.3);
};

@test fn blink_phases() void = {
	const on = blink_at(100);
	assert(on.alpha == 1.0 && on.wait_ms == 350);
	const fading = blink_at(525);
	assert(fading.alpha < 1.0 && fading.alpha > 0.0 && fading.wait_ms == 33);
	const off = blink_at(700);
	assert(off.alpha == 0.0 && off.wait_ms == 150);
	const rising = blink_at(925);
	assert(rising.alpha > 0.0 && rising.alpha < 1.0 && rising.wait_ms == 33);
	// The cycle repeats.
	assert(blink_at(1100).alpha == 1.0);
	assert(blink_at(0).alpha == 1.0);
	// fades are paced, and it stops blinking once left alone
	assert(blink_at(REST_AFTER + 700).alpha == 1.0);
};

@test fn trail_corner_rates() void = {
	// Moving right: the right corners (cu = 1) are faster than the left ones.
	const right = corner_rate(1.0, 0.5, 100.0, 0.0);
	const left = corner_rate(0.0, 0.5, 100.0, 0.0);
	assert(right > left);
	// Moving diagonally down: bottom right is the fastest, top left is the slowest.
	const lead = corner_rate(1.0, 1.0, 50.0, 50.0);
	const tail = corner_rate(0.0, 0.0, 50.0, 50.0);
	assert(lead == TRAIL_FAST);
	assert(tail == TRAIL_SLOW);
	// A tiny shift: all corners are fast.
	assert(corner_rate(0.0, 0.0, 0.1, 0.0) == TRAIL_FAST);
};

@test fn trail_alpha_fades_with_distance() void = {
	assert(trail_alpha(0.0, 78.0) == 1.0);
	assert(trail_alpha(1000.0, 78.0) == 0.25);
	assert(trail_alpha(39.0, 78.0) < 1.0);
	assert(trail_alpha(10.0, 0.0) == 1.0);
};

@test fn blur_sample_count() void = {
	assert(blur_samples(0.0) == 1);
	assert(blur_samples(1.9) == 1);
	assert(blur_samples(-1.9) == 1);
	assert(blur_samples(4.0) == 2);
	assert(blur_samples(9.0) == 4);
	assert(blur_samples(500.0) == 8);
	assert(blur_samples(-500.0) == 8);
};

@test fn spring_settles_without_overshoot() void = {
	let v = 0.0f32;
	let x = 0.0f32;
	let peak = 0.0f32;
	for (let i = 0z; i < 200; i += 1) {
		x = spring(x, &v, 100.0f32, 14.0f32, 0.016f32, 0.05f32);
		if (x > peak) {
			peak = x;
		};
	};
	assert(x == 100.0f32 && v == 0.0f32);
	assert(peak <= 100.0f32);
	// one huge step (animations off) lands at once
	let v2 = 0.0f32;
	assert(spring(0.0f32, &v2, 50.0f32, 14.0f32, 10.0f32, 0.05f32) == 50.0f32);
};
